package ch.paynesh.pos.printing;

import java.util.Locale;

import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import ch.paynesh.pos.common.ApiException;

/**
 * The print bridge of a USB printer (change add-escpos-printers, design D5, D8): authenticated with
 * {@code Authorization: Bridge <token>}, it serves only that printer. Works on hosted installations too.
 */
@RestController
@RequestMapping("/bridge")
@Tag(name = "Print bridge")
public class BridgeController {

	private final BridgeJobs jobs;

	private final BridgeTestPrints tests;

	public BridgeController(BridgeJobs jobs, BridgeTestPrints tests) {
		this.jobs = jobs;
		this.tests = tests;
	}

	/**
	 * {@code status} is the printer's state as the bridge read it (ready, offline, paper end, cover open, paper near
	 * end, unknown), {@code statusDetail} an optional explanation.
	 */
	public record PollRequest(@Size(max = 20) String status, @Size(max = 200) String statusDetail) {
	}

	/**
	 * {@code job}: the job to print now, or null; {@code test}: a test ticket to print, or null; {@code waiting}: the
	 * printer's jobs waiting or being printed.
	 */
	public record PollView(BridgeJobs.Delivery job, BridgeTestPrints.TestDelivery test, int waiting) {
	}

	public record JobResultRequest(@NotNull Integer attempt, @NotNull BridgeJobs.Outcome outcome,
			@Size(max = 150) String reason, @Size(max = 20) String status) {
	}

	public record TestResultRequest(@NotNull BridgeJobs.Outcome outcome, @Size(max = 150) String reason) {
	}

	@PostMapping("/poll")
	@Operation(summary = "Report the printer's state and take the next job",
			description = "Called every 2 s; counts as the bridge's heartbeat (no poll for 15 s: \"print bridge not "
					+ "connected\"). Takes the oldest due job (at most one at a time; data is base64 ESC/POS) and a "
					+ "waiting test print. 401 when the printer was deleted or paired with another device.")
	public PollView poll(@AuthenticationPrincipal BridgePrincipal bridge, @Valid @RequestBody(required = false) PollRequest r) {
		long printerId = bridge.printerId();
		jobs.reportStatus(printerId, state(r == null ? null : r.status()), r == null ? null : r.statusDetail());
		var job = jobs.claimNext(printerId).orElse(null);
		return new PollView(job, tests.take(printerId).orElse(null), jobs.waiting(printerId));
	}

	@PostMapping("/jobs/{id}/result")
	@ResponseStatus(HttpStatus.NO_CONTENT)
	@Operation(summary = "Report what happened to a job",
			description = "PRINTED: all data accepted, no error afterwards. NOT_SENT: nothing was sent (reason e.g. "
					+ "\"paper end\"); the job waits and is taken again later. UNCLEAR: data may have reached the "
					+ "printer; the job is never sent again automatically. 409 when the job is not being printed with "
					+ "this attempt (e.g. it timed out after 60 s); nothing changes.")
	public void jobResult(@AuthenticationPrincipal BridgePrincipal bridge, @PathVariable long id,
			@Valid @RequestBody JobResultRequest r) {
		if (r.status() != null) {
			jobs.reportStatus(bridge.printerId(), state(r.status()), null);
		}
		jobs.report(bridge.printerId(), id, r.attempt(), r.outcome(), r.reason());
	}

	@PostMapping("/tests/{id}/result")
	@ResponseStatus(HttpStatus.NO_CONTENT)
	@Operation(summary = "Report what happened to a test print",
			description = "404 when no admin waits for this test print any more.")
	public void testResult(@AuthenticationPrincipal BridgePrincipal bridge, @PathVariable String id,
			@Valid @RequestBody TestResultRequest r) {
		if (!tests.complete(bridge.printerId(), id, BridgeJobs.result(r.outcome(), r.reason()))) {
			throw ApiException.notFound("Test print");
		}
	}

	/** "paper end", "PAPER_END", ...; unknown values count as unknown. */
	static PrinterState state(String value) {
		if (value == null || value.isBlank()) {
			return PrinterState.UNKNOWN;
		}
		try {
			return PrinterState.valueOf(value.trim().toUpperCase(Locale.ROOT).replace(' ', '_'));
		}
		catch (IllegalArgumentException ex) {
			return PrinterState.UNKNOWN;
		}
	}

}
