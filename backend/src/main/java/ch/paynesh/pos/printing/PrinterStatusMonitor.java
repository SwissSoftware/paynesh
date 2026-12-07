package ch.paynesh.pos.printing;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import jakarta.annotation.PreDestroy;

/**
 * Keeps each printer's last known state in memory (design D4). The print worker reports what every delivery attempt
 * showed; while a printer has nothing to print, it is checked every {@code pos.printing.status-interval}, so an
 * offline printer is noticed before the next ticket arrives. The idle check can only tell ready from offline.
 */
@Component
public class PrinterStatusMonitor {

	private static final Logger log = LoggerFactory.getLogger(PrinterStatusMonitor.class);

	/** {@code detail} explains the state further, e.g. "print bridge not connected", or is null. */
	public record Status(PrinterState state, String detail, Instant checkedAt) {

		public Status(PrinterState state, Instant checkedAt) {
			this(state, null, checkedAt);
		}

	}

	private static final Status UNKNOWN = new Status(PrinterState.UNKNOWN, null);

	/** A USB printer whose bridge has not polled for this long is offline (change add-escpos-printers, design D7). */
	static final Duration BRIDGE_TIMEOUT = Duration.ofSeconds(15);

	static final String BRIDGE_NOT_CONNECTED = "print bridge not connected";

	/** When each USB printer's bridge last polled. */
	private final Map<Long, Instant> bridgePolls = new ConcurrentHashMap<>();

	private final PrinterRepository printers;

	private final PrintJobRepository jobs;

	private final PrinterTransports transports;

	private final Clock clock;

	private final Duration interval;

	private final Map<Long, Status> statuses = new ConcurrentHashMap<>();

	private final Set<Long> busy = ConcurrentHashMap.newKeySet();

	private final ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor();

	public PrinterStatusMonitor(PrinterRepository printers, PrintJobRepository jobs, PrinterTransports transports,
			Clock clock, @Value("${pos.printing.status-interval:10s}") Duration interval) {
		this.printers = printers;
		this.jobs = jobs;
		this.transports = transports;
		this.clock = clock;
		this.interval = interval;
	}

	/** Drops what is known about a deleted printer. */
	public void forget(long printerId) {
		statuses.remove(printerId);
		bridgePolls.remove(printerId);
	}

	/** The printer's last known state; looks the printer up to tell USB printers apart. */
	public Status status(long printerId) {
		return printers.findById(printerId).map(this::status).orElse(UNKNOWN);
	}

	/**
	 * The printer's last known state. A USB printer's state comes from its print bridge; without a poll for
	 * {@link #BRIDGE_TIMEOUT} it is offline with "print bridge not connected" (design D7).
	 */
	public Status status(Printer printer) {
		Status known = statuses.getOrDefault(printer.id(), UNKNOWN);
		if (printer.connection() != Printer.Connection.USB) {
			return known;
		}
		Instant last = bridgePolls.get(printer.id());
		if (!bridgeConnected(printer.id())) {
			return new Status(PrinterState.OFFLINE, BRIDGE_NOT_CONNECTED, last);
		}
		return known;
	}

	/** Whether the printer's print bridge polled within {@link #BRIDGE_TIMEOUT}. */
	public boolean bridgeConnected(long printerId) {
		Instant last = bridgePolls.get(printerId);
		return last != null && last.plus(BRIDGE_TIMEOUT).isAfter(clock.instant());
	}

	/** A print bridge polled and reported its printer's state ({@code detail} may be null). */
	void bridgeReported(long printerId, PrinterState state, String detail) {
		bridgePolls.put(printerId, clock.instant());
		update(printerId, state == null ? PrinterState.UNKNOWN : state, detail);
	}

	/** Called by the worker after each delivery attempt. */
	void reported(long printerId, PrintResult result) {
		PrinterState state = PrinterState.from(result);
		if (state != null) {
			update(printerId, state);
		}
	}

	/** Starts a check for every active, idle printer whose last check is older than the interval. */
	public void checkDue() {
		for (Printer printer : dueForCheck()) {
			if (busy.add(printer.id())) {
				executor.submit(() -> {
					try {
						check(printer);
					}
					finally {
						busy.remove(printer.id());
					}
				});
			}
		}
	}

	/** Checks all due printers now, in the calling thread. */
	public void checkDueNow() {
		dueForCheck().forEach(this::check);
	}

	private java.util.List<Printer> dueForCheck() {
		Instant now = clock.instant();
		return printers.findAll()
			.stream()
			.filter(Printer::active)
			.filter(Printer::networked)
			.filter(p -> {
				Instant last = statuses.getOrDefault(p.id(), UNKNOWN).checkedAt();
				return last == null || !last.plus(interval).isAfter(now);
			})
			.filter(p -> !jobs.hasJobsInProgress(p.id()))
			.toList();
	}

	private void check(Printer printer) {
		update(printer.id(), transports.of(printer).status(printer));
	}

	private void update(long printerId, PrinterState state) {
		update(printerId, state, null);
	}

	private void update(long printerId, PrinterState state, String detail) {
		Status previous = statuses.put(printerId, new Status(state, detail, clock.instant()));
		if (previous != null && previous.state() != state) {
			log.info("Printer {} is now {}", printerId, state.apiValue());
		}
	}

	@PreDestroy
	void stop() {
		executor.shutdownNow();
	}

}
