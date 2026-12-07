package ch.paynesh.pos.printing;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;

/**
 * Makes jobs unclear that a print bridge took and never reported (change add-escpos-printers, design D5). Runs on
 * hosted installations too, where bridges are the only way to print. Tests switch it off and call
 * {@link BridgeJobs#expireClaims()} directly.
 */
@Configuration
@EnableScheduling
@ConditionalOnProperty(name = "pos.printing.worker-enabled", havingValue = "true", matchIfMissing = true)
class BridgeScheduler {

	private final BridgeJobs jobs;

	BridgeScheduler(BridgeJobs jobs) {
		this.jobs = jobs;
	}

	@Scheduled(fixedDelayString = "${pos.printing.poll-interval:1s}")
	void tick() {
		jobs.expireClaims();
	}

}
