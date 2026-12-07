package ch.paynesh.pos.printing;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.Optional;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import ch.paynesh.pos.common.ApiException;

/**
 * Delivers the jobs of USB printers through their print bridge (change add-escpos-printers, design D5) with the
 * guarantees of {@link PrintWorker}: one job at a time in creation order, the oldest pending first, never sent twice
 * automatically. A bridge takes a job when it polls and reports the outcome; a job it never reports becomes unclear
 * after {@link #CLAIM_TIMEOUT}.
 */
@Service
public class BridgeJobs {

	private static final Logger log = LoggerFactory.getLogger(BridgeJobs.class);

	static final Duration CLAIM_TIMEOUT = Duration.ofSeconds(60);

	static final String BRIDGE_STOPPED = "print bridge stopped while printing" + EposClient.CHECK;

	/** What the bridge reports about a job. */
	public enum Outcome {

		/** The printer accepted all data and reported no error afterwards. */
		PRINTED,
		/** Nothing was sent (offline, cover open, paper end): the job waits. */
		NOT_SENT,
		/** Data may have reached the printer: the job is never sent again automatically. */
		UNCLEAR

	}

	/** A job for the bridge: its id, attempt number, and the ESC/POS bytes in base64. */
	public record Delivery(long id, int attempt, String data) {
	}

	private final PrintJobRepository jobs;

	private final PrinterRepository printers;

	private final EscPosEncoder encoder;

	private final PrinterStatusMonitor monitor;

	private final Clock clock;

	public BridgeJobs(PrintJobRepository jobs, PrinterRepository printers, EscPosEncoder encoder,
			PrinterStatusMonitor monitor, Clock clock) {
		this.jobs = jobs;
		this.printers = printers;
		this.encoder = encoder;
		this.monitor = monitor;
		this.clock = clock;
	}

	/** The bridge reported its printer's state; it counts as connected for {@link PrinterStatusMonitor}. */
	public void reportStatus(long printerId, PrinterState state, String detail) {
		monitor.bridgeReported(printerId, state, detail);
	}

	/**
	 * Takes the printer's oldest pending job whose turn has come, unless the bridge still has one. The printer row is
	 * locked, so two polls never take two jobs.
	 */
	@Transactional
	public Optional<Delivery> claimNext(long printerId) {
		Printer printer = printers.findByIdForUpdate(printerId).orElse(null);
		if (printer == null || printer.connection() != Printer.Connection.USB) {
			return Optional.empty();
		}
		if (!printer.active()) {
			// Inactive printers receive nothing (change redirect-open-tickets, design D1).
			jobs.failAllPending(printerId, PrintJobs.NO_ACTIVE_PRINTER);
			return Optional.empty();
		}
		if (jobs.findClaimed(printerId).isPresent()) {
			return Optional.empty();
		}
		Instant now = clock.instant();
		PrintJob job = jobs.findNextPending(printerId).orElse(null);
		if (job == null || (job.nextAttemptAt() != null && job.nextAttemptAt().isAfter(now))
				|| !jobs.claim(job.id(), printerId, now)) {
			return Optional.empty();
		}
		byte[] data = encoder.encode(Ticket.decode(job.content()), printer.paperWidth());
		return Optional.of(new Delivery(job.id(), job.attempts() + 1, Base64.getEncoder().encodeToString(data)));
	}

	/** How many of the printer's jobs wait or are being printed. */
	public int waiting(long printerId) {
		return jobs.countWaiting(printerId);
	}

	/**
	 * Records the bridge's outcome for the job, like the worker does: printed; wait with growing pauses; or unclear.
	 * Only accepted while the job is still being printed with that attempt; otherwise 409 and nothing changes.
	 */
	@Transactional
	public void report(long printerId, long jobId, int attempt, Outcome outcome, String reason) {
		PrintJob job = jobs.findForUpdate(jobId)
			.filter(j -> j.printerId() != null && j.printerId() == printerId)
			.orElseThrow(() -> ApiException.notFound("Ticket"));
		if (job.status() != PrintJob.Status.PRINTING || job.attempts() != attempt) {
			log.warn("Print bridge of printer {} reported attempt {} of ticket {}, which is {} at attempt {}; ignored",
					printerId, attempt, jobId, job.status(), job.attempts());
			throw new ApiException(HttpStatus.CONFLICT, "The ticket is not being printed with this attempt",
					java.util.Map.of());
		}
		PrintResult result = result(outcome, reason);
		Instant now = clock.instant();
		monitor.reported(printerId, result);
		switch (result) {
			case PrintResult.Printed p -> jobs.markPrinted(jobId, now);
			case PrintResult.NotPrinted n -> jobs.waitFor(jobId, n.error(), now.plus(PrintWorker.pause(job.attempts())));
			case PrintResult.Unclear u -> {
				log.warn("Ticket {} for order {} on {} is unclear: {}", jobId, job.orderId(), job.printerName(),
						u.error());
				jobs.markUnclear(jobId, u.error());
			}
			case PrintResult.Failed f -> jobs.markFailed(jobId, f.error());
		}
	}

	/** The outcome as the worker's result, with the reasons it uses. */
	static PrintResult result(Outcome outcome, String reason) {
		String r = reason == null || reason.isBlank() ? null : reason.trim();
		return switch (outcome) {
			case PRINTED -> new PrintResult.Printed();
			case NOT_SENT -> new PrintResult.NotPrinted(r == null ? EposClient.OFFLINE : r);
			case UNCLEAR -> new PrintResult.Unclear(
					r == null ? EposClient.NO_ANSWER : r.endsWith(EposClient.CHECK) ? r : r + EposClient.CHECK);
		};
	}

	/** Jobs a bridge took more than {@link #CLAIM_TIMEOUT} ago without reporting become unclear (design D5). */
	public void expireClaims() {
		int count = jobs.markExpiredClaimsUnclear(BRIDGE_STOPPED, clock.instant().minus(CLAIM_TIMEOUT));
		if (count > 0) {
			log.warn("{} ticket(s) taken by a print bridge got no result in time; marked unclear", count);
		}
	}

}
