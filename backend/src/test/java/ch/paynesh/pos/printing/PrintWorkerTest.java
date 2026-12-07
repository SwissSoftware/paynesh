package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.test.context.TestPropertySource;

import ch.paynesh.pos.support.FakeEposPrinter;

/**
 * Delivery of queued tickets against a fake printer (spec ticket-printing, "Print status, retry, and failure
 * visibility", "Wait for the printer instead of failing", "Crash-safe delivery", and "No duplicate production
 * tickets").
 */
@TestPropertySource(properties = "pos.printing.epos-timeout=300ms")
class PrintWorkerTest extends PrintingTestSupport {

	private String waiter;

	private long cola;

	private long pizza;

	@BeforeEach
	void setUp() throws Exception {
		waiter = waiterToken();
		cola = item("Drinks", "Cola", Station.BAR);
		pizza = item("Pizzas", "Margherita", Station.KITCHEN);
	}

	@Test
	void printedTicketIsSentExactlyOnce() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		long id = sendOrder(waiter, "12", line(cola, 2));

		worker.deliverDue();
		clock.advance(Duration.ofMinutes(5));
		worker.deliverDue();

		assertThat(bar.requests).singleElement().satisfies(r -> assertThat(r).contains("2 x Cola"));
		PrintJob job = job(id, Station.BAR);
		assertThat(job.status()).isEqualTo(PrintJob.Status.PRINTED);
		assertThat(job.attempts()).isEqualTo(1);
	}

	@Test
	void offlinePrinterIsWaitedForWithoutLimitAndPrintsOnceReachable() throws Exception {
		long kitchenId = printer("Kitchen", OFFLINE, Station.KITCHEN);
		long id = sendOrder(waiter, "12", line(pizza, 1));

		runFor(Duration.ofMinutes(10));

		PrintJob job = job(id, Station.KITCHEN);
		assertThat(job.status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(job.waitingReason()).isEqualTo("printer offline");
		assertThat(job.attempts()).isGreaterThan(30);
		as(waiter, get("/orders")).andExpect(jsonPath("$[0].printStatus").value("pending"))
			.andExpect(jsonPath("$[0].printError").value("printer offline"));

		var kitchen = fakePrinter();
		printerRepository.update(kitchenId, "Kitchen", kitchen.address(), "local_printer", true, false, true);
		runFor(Duration.ofSeconds(20));

		assertThat(kitchen.requests).hasSize(1);
		assertThat(job(id, Station.KITCHEN).status()).isEqualTo(PrintJob.Status.PRINTED);
		assertThat(job(id, Station.KITCHEN).waitingReason()).isNull();
	}

	@Test
	void retriesDoNotStartBeforeTheirTime() throws Exception {
		printer("Kitchen", OFFLINE, Station.KITCHEN);
		long id = sendOrder(waiter, "12", line(pizza, 1));

		worker.deliverDue();
		worker.deliverDue();

		assertThat(job(id, Station.KITCHEN).attempts()).isEqualTo(1);
		assertThat(job(id, Station.KITCHEN).status()).isEqualTo(PrintJob.Status.PENDING);
	}

	@Test
	void paperEndIsRetriedAndPrintsOnceThePaperIsBack() throws Exception {
		var kitchen = fakePrinter();
		printer("Kitchen", kitchen.address(), Station.KITCHEN);
		kitchen.answer(FakeEposPrinter.response(false, "EPTR_REC_EMPTY"));
		kitchen.answer(FakeEposPrinter.response(false, "EPTR_REC_EMPTY"));
		long id = sendOrder(waiter, "12", line(pizza, 1));

		runUntilDone(id, Station.KITCHEN);

		assertThat(kitchen.requests).hasSize(3);
		assertThat(job(id, Station.KITCHEN).status()).isEqualTo(PrintJob.Status.PRINTED);
	}

	@Test
	void longPaperChangePrintsAllWaitingTicketsInOrderWithoutFailing() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		bar.paperEnd(true);
		List<Long> orders = new ArrayList<>();
		for (int i = 1; i <= 5; i++) {
			orders.add(sendOrder(waiter, "T" + i, line(cola, i)));
			runFor(Duration.ofSeconds(45));
		}
		assertThat(orders).allSatisfy(o -> assertThat(job(o, Station.BAR).status()).isEqualTo(PrintJob.Status.PENDING));
		// Only the first ticket is tried; the others wait behind it.
		assertThat(job(orders.get(0), Station.BAR).waitingReason()).isEqualTo("paper end");
		assertThat(bar.requests).allSatisfy(r -> assertThat(r).contains("Table T1"));

		bar.paperEnd(false);
		runFor(Duration.ofSeconds(20));

		assertThat(orders).allSatisfy(o -> assertThat(job(o, Station.BAR).status()).isEqualTo(PrintJob.Status.PRINTED));
		List<String> printed = bar.printedTickets();
		assertThat(printed).hasSize(5);
		for (int i = 0; i < 5; i++) {
			assertThat(printed.get(i)).contains("Table T" + (i + 1));
		}
	}

	@Test
	void wrongDeviceIdFailsAtOnce() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		bar.answer(FakeEposPrinter.response(false, "DeviceNotFound"));
		long id = sendOrder(waiter, "12", line(cola, 1));

		worker.deliverDue();

		assertThat(job(id, Station.BAR).status()).isEqualTo(PrintJob.Status.FAILED);
		assertThat(job(id, Station.BAR).lastError()).isEqualTo("device ID not found on the printer");
	}

	@Test
	void ticketLeftInPrintingAtStartupBecomesUnclearAndIsNotSentAgain() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		long id = sendOrder(waiter, "12", line(cola, 1));
		PrintJob started = job(id, Station.BAR);
		// The process stopped after the ticket was handed to the printer but before the answer was recorded.
		jobRepository.startAttempt(started.id(), started.printerId(), clock.instant());

		worker.recoverInterrupted();
		worker.deliverDue();
		clock.advance(Duration.ofMinutes(5));
		worker.deliverDue();

		assertThat(bar.requests).isEmpty();
		PrintJob job = job(id, Station.BAR);
		assertThat(job.status()).isEqualTo(PrintJob.Status.UNCLEAR);
		assertThat(job.lastError()).isEqualTo(PrintWorker.INTERRUPTED);
		assertThat(job.needsResolution()).isTrue();
	}

	@Test
	void ticketIsMarkedPrintingWhileThePrinterHasIt() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		long id = sendOrder(waiter, "12", line(cola, 1));
		bar.onRequest(() -> statusSeenByPrinter = job(id, Station.BAR).status());

		worker.deliverDue();

		assertThat(statusSeenByPrinter).isEqualTo(PrintJob.Status.PRINTING);
		assertThat(job(id, Station.BAR).status()).isEqualTo(PrintJob.Status.PRINTED);
	}

	private volatile PrintJob.Status statusSeenByPrinter;

	@Test
	void unclearOutcomeIsNotRetried() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		bar.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofSeconds(1)));
		long id = sendOrder(waiter, "12", line(cola, 1));

		worker.deliverDue();
		clock.advance(Duration.ofMinutes(5));
		worker.deliverDue();

		assertThat(bar.requests).hasSize(1);
		PrintJob job = job(id, Station.BAR);
		assertThat(job.status()).isEqualTo(PrintJob.Status.UNCLEAR);
		assertThat(job.lastError()).isEqualTo(EposClient.NO_ANSWER);
		as(waiter, get("/orders")).andExpect(jsonPath("$[0].printStatus").value("unclear"));
	}

	@Test
	void ticketsOfOnePrinterPrintInOrderAndAStuckPrinterDoesNotHoldUpTheOther() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		printer("Kitchen", OFFLINE, Station.KITCHEN);
		long first = sendOrder(waiter, "1", line(cola, 1), line(pizza, 1));
		long second = sendOrder(waiter, "2", line(cola, 2));

		worker.deliverDue();

		assertThat(bar.requests).hasSize(2);
		assertThat(bar.requests.get(0)).contains("Table 1");
		assertThat(bar.requests.get(1)).contains("Table 2");
		assertThat(job(first, Station.KITCHEN).status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(job(second, Station.BAR).status()).isEqualTo(PrintJob.Status.PRINTED);
	}

	@Test
	void laterTicketWaitsWhileTheOneBeforeIsRetried() throws Exception {
		var bar = fakePrinter();
		printer("Bar", bar.address(), Station.BAR);
		bar.answer(FakeEposPrinter.response(false, "EPTR_COVER_OPEN"));
		long first = sendOrder(waiter, "1", line(cola, 1));
		long second = sendOrder(waiter, "2", line(cola, 1));

		worker.deliverDue();
		assertThat(bar.requests).hasSize(1);
		assertThat(job(second, Station.BAR).status()).isEqualTo(PrintJob.Status.PENDING);

		clock.advance(Duration.ofSeconds(2));
		worker.deliverDue();

		assertThat(bar.requests).hasSize(3);
		assertThat(bar.requests.get(1)).contains("Table 1");
		assertThat(bar.requests.get(2)).contains("Table 2");
		assertThat(job(first, Station.BAR).status()).isEqualTo(PrintJob.Status.PRINTED);
	}

	@Test
	void pendingTicketOfAPrinterDeactivatedAfterwardsFailsAndIsNotSent() throws Exception {
		var bar = fakePrinter();
		long barId = printer("Bar", bar.address(), Station.BAR);
		long id = sendOrder(waiter, "12", line(cola, 1));
		printerRepository.update(barId, "Bar", bar.address(), "local_printer", true, false, false);

		worker.deliverDue();
		assertThat(job(id, Station.BAR).status()).isEqualTo(PrintJob.Status.PENDING);
		// A worker that picked the printer before it was deactivated.
		worker.drain(barId);

		assertThat(bar.requests).isEmpty();
		PrintJob job = job(id, Station.BAR);
		assertThat(job.status()).isEqualTo(PrintJob.Status.FAILED);
		assertThat(job.lastError()).isEqualTo("no active printer");
	}

	@Test
	void startupFailsPendingTicketsOfInactivePrintersOnly() throws Exception {
		var bar = fakePrinter();
		var kitchen = fakePrinter();
		long barId = printer("Bar", bar.address(), Station.BAR);
		printer("Kitchen", kitchen.address(), Station.KITCHEN);
		long id = sendOrder(waiter, "12", line(cola, 1), line(pizza, 1));
		printerRepository.update(barId, "Bar", bar.address(), "local_printer", true, false, false);

		worker.startup();

		assertThat(job(id, Station.BAR).status()).isEqualTo(PrintJob.Status.FAILED);
		assertThat(job(id, Station.BAR).lastError()).isEqualTo("no active printer");
		assertThat(job(id, Station.KITCHEN).status()).isEqualTo(PrintJob.Status.PENDING);
		worker.deliverDue();
		assertThat(bar.requests).isEmpty();
		assertThat(kitchen.requests).hasSize(1);
	}

	@Test
	void usbPrinterJobsAreLeftForItsPrintBridge() throws Exception {
		long counter = printerRepository.insert(new PrinterRepository.Fields("Counter", null, "local_printer", true,
				false, true, Printer.Connection.USB, null, Printer.PaperWidth.MM80,
				new Printer.UsbIdentity(0x36FC, 0x8002, null)));
		assign(counter, "Drinks");
		long id = sendOrder(waiter, "12", line(cola, 1));

		assertThat(jobRepository.findPrintersWithDueJobs(clock.instant())).doesNotContain(counter);
		worker.deliverDue();
		worker.drain(counter);
		monitor.checkDueNow();

		PrintJob job = jobs(id).stream().filter(j -> j.printerId() == counter).findFirst().orElseThrow();
		assertThat(job.status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(job.attempts()).isZero();
		// Not checked by the server; without a bridge it is offline (design D7).
		assertThat(monitor.status(counter).state()).isEqualTo(PrinterState.OFFLINE);
		assertThat(monitor.status(counter).detail()).isEqualTo("print bridge not connected");
	}

	@Autowired
	private PrinterRepository printersForWorker;

	@Autowired
	private PrinterTransports transports;

	@Autowired
	private PrinterStatusMonitor monitor;

	@Test
	void ticketMovedAfterItWasReadIsNotSentToTheOldPrinter() throws Exception {
		var old = fakePrinter();
		var target = fakePrinter();
		long oldId = printer("Bar", old.address(), Station.BAR);
		long targetId = printerRepository.insert("Bar 2", target.address(), "local_printer", true, false, true);
		long id = sendOrder(waiter, "12", line(cola, 1));
		// The job moves to another printer right after the worker read it.
		var racing = new PrintJobRepository(jdbc) {
			@Override
			public java.util.Optional<PrintJob> findNextPending(long printerId) {
				var next = super.findNextPending(printerId);
				next.ifPresent(j -> jdbc.sql("UPDATE print_job SET printer_id = ? WHERE id = ?")
					.params(targetId, j.id())
					.update());
				return next;
			}
		};
		var worker = new PrintWorker(racing, printersForWorker, transports, clock, monitor);

		worker.drain(oldId);
		worker.stop();

		assertThat(old.requests).isEmpty();
		PrintJob job = jobs(id).get(0);
		assertThat(job.status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(job.printerId()).isEqualTo(targetId);
		assertThat(job.attempts()).isZero();
	}

	@Test
	void pausesGrowUpToSixteenSeconds() {
		assertThat(PrintWorker.pause(1)).hasSeconds(2);
		assertThat(PrintWorker.pause(2)).hasSeconds(4);
		assertThat(PrintWorker.pause(3)).hasSeconds(8);
		assertThat(PrintWorker.pause(4)).hasSeconds(16);
		assertThat(PrintWorker.pause(9)).hasSeconds(16);
	}

	/** Runs the worker, moving the clock to each next attempt, until the ticket is printed or failed. */
	private Instant runUntilDone(long orderId, Station station) {
		for (int i = 0; i < 100; i++) {
			worker.deliverDue();
			PrintJob job = job(orderId, station);
			if (job.status() != PrintJob.Status.PENDING) {
				return clock.instant();
			}
			clock.set(job.nextAttemptAt().toString());
		}
		throw new AssertionError("ticket still pending");
	}

	/** Runs the worker for {@code duration} of clock time, one second at a time. */
	private void runFor(Duration duration) {
		Instant end = clock.instant().plus(duration);
		while (clock.instant().isBefore(end)) {
			worker.deliverDue();
			clock.advance(Duration.ofSeconds(1));
		}
		worker.deliverDue();
	}

}
