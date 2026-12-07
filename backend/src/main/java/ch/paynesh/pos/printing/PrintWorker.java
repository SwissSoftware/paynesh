package ch.paynesh.pos.printing;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;

/**
 * Delivers queued tickets (design D3; harden-printing-for-events D1, D2). Each printer is served by one task at a time
 * and only its oldest pending job is sent, so tickets arrive in order and a stuck printer does not hold up the other
 * one. When the printer certainly printed nothing (offline, paper end, cover open) the job waits with growing pauses,
 * without a time limit, and later jobs wait behind it. When it may have printed, the job becomes unclear and is never
 * sent again automatically; configuration errors fail at once.
 */
@Component
public class PrintWorker {

	private static final Logger log = LoggerFactory.getLogger(PrintWorker.class);

	private static final Duration MAX_PAUSE = Duration.ofSeconds(16);

	static final String INTERRUPTED = "system restarted while printing; check the ticket and reprint if needed";

	private final PrintJobRepository jobs;

	private final PrinterRepository printers;

	private final PrinterTransports transports;

	private final Clock clock;

	private final PrinterStatusMonitor monitor;

	private final Set<Long> busy = ConcurrentHashMap.newKeySet();

	private final ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor();

	public PrintWorker(PrintJobRepository jobs, PrinterRepository printers, PrinterTransports transports, Clock clock,
			PrinterStatusMonitor monitor) {
		this.jobs = jobs;
		this.printers = printers;
		this.transports = transports;
		this.clock = clock;
		this.monitor = monitor;
	}

	/** Runs once at startup, before the scheduler starts the worker. */
	@PostConstruct
	void startup() {
		recoverInterrupted();
		failPendingOfInactivePrinters();
	}

	/**
	 * A job still marked as printing was sent by a process that stopped before it recorded the answer, so it may have
	 * printed (design D2).
	 */
	void recoverInterrupted() {
		// Jobs a print bridge took less than the claim timeout ago may still be reported (add-escpos-printers, D5).
		int count = jobs.markInterruptedUnclear(INTERRUPTED, clock.instant().minus(BridgeJobs.CLAIM_TIMEOUT));
		if (count > 0) {
			log.warn("{} ticket(s) were being printed when the system stopped; marked unclear", count);
		}
	}

	/**
	 * Pending jobs of printers that are already inactive would never print: they fail with "no active printer" (change
	 * redirect-open-tickets, design D1).
	 */
	void failPendingOfInactivePrinters() {
		int count = jobs.failPendingOfInactivePrinters(PrintJobs.NO_ACTIVE_PRINTER);
		if (count > 0) {
			log.warn("{} pending ticket(s) of inactive printers marked failed", count);
		}
	}

	/** Starts a delivery task for every printer that has a due job and none running. */
	public void dispatch() {
		for (long printerId : jobs.findPrintersWithDueJobs(clock.instant())) {
			if (busy.add(printerId)) {
				executor.submit(() -> {
					try {
						drain(printerId);
					}
					catch (RuntimeException ex) {
						log.error("Printing to printer {} failed unexpectedly", printerId, ex);
					}
					finally {
						busy.remove(printerId);
					}
				});
			}
		}
	}

	/** Delivers all due jobs now, in the calling thread. */
	public void deliverDue() {
		jobs.findPrintersWithDueJobs(clock.instant()).forEach(this::drain);
	}

	/** Sends this printer's jobs in order until none is left or the oldest has to wait for its next attempt. */
	void drain(long printerId) {
		while (true) {
			PrintJob job = jobs.findNextPending(printerId).orElse(null);
			Instant now = clock.instant();
			if (job == null || (job.nextAttemptAt() != null && job.nextAttemptAt().isAfter(now))) {
				return;
			}
			Printer printer = printers.findById(printerId).orElse(null);
			if (printer == null) {
				jobs.markFailed(job.id(), PrintJobs.NO_PRINTER);
				continue;
			}
			if (!printer.active()) {
				// Inactive printers receive nothing (change redirect-open-tickets, design D1).
				jobs.failPending(job.id(), printerId, PrintJobs.NO_ACTIVE_PRINTER);
				continue;
			}
			if (!printer.networked()) {
				// A USB printer's jobs are taken by its print bridge (change add-escpos-printers, design D5).
				return;
			}
			if (!jobs.startAttempt(job.id(), printerId, now)) {
				// Redirected or discarded since it was read: not this printer's job any more (design D4).
				return;
			}
			PrintResult result = transports.of(printer).print(printer, Ticket.decode(job.content()));
			Instant done = clock.instant();
			monitor.reported(printerId, result);
			switch (result) {
				case PrintResult.Printed p -> jobs.markPrinted(job.id(), done);
				case PrintResult.NotPrinted n -> {
					jobs.waitFor(job.id(), n.error(), done.plus(pause(job.attempts() + 1)));
					return;
				}
				case PrintResult.Unclear u -> {
					log.warn("Ticket {} for order {} on {} is unclear: {}", job.id(), job.orderId(), printer.name(),
							u.error());
					jobs.markUnclear(job.id(), u.error());
				}
				case PrintResult.Failed f -> {
					log.warn("Ticket {} for order {} failed on {}: {}", job.id(), job.orderId(), printer.name(),
							f.error());
					jobs.markFailed(job.id(), f.error());
				}
			}
		}
	}

	/** 2, 4, 8, 16, 16, ... seconds after the given attempt. */
	static Duration pause(int attempt) {
		Duration pause = Duration.ofSeconds(1L << Math.min(attempt, 4));
		return pause.compareTo(MAX_PAUSE) > 0 ? MAX_PAUSE : pause;
	}

	@PreDestroy
	void stop() {
		executor.shutdownNow();
	}

}
