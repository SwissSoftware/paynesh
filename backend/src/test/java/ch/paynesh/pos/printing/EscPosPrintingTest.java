package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;

import java.time.Duration;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

import ch.paynesh.pos.support.FakeEscPosPrinter;

/** Spec ticket-printing "Printing to ESC/POS network printers" (change add-escpos-printers, task 3.2). */
class EscPosPrintingTest extends PrintingTestSupport {

	@Autowired
	private PrinterStatusMonitor monitor;

	private final FakeEscPosPrinter kitchen;

	EscPosPrintingTest() throws Exception {
		kitchen = new FakeEscPosPrinter();
	}

	@AfterEach
	void stopFake() {
		kitchen.close();
	}

	private long escposPrinter(String name) {
		return printerRepository.insert(new PrinterRepository.Fields(name, kitchen.host(), "local_printer", true, false,
				true, Printer.Connection.ESCPOS, kitchen.port(), Printer.PaperWidth.MM80, null));
	}

	@Test
	void kitchenTicketPrintsWithItsNumber() throws Exception {
		long id = escposPrinter("Kitchen");
		long pizza = item("Pizza", "Margherita", Station.KITCHEN);
		assign(id, "Pizza");
		long order = sendOrder(waiterToken(), "12", line(pizza, 2));

		worker.deliverDue();

		assertThat(kitchen.texts()).singleElement()
			.satisfies(t -> assertThat(t).contains("KITCHEN 0001", "2 x Margherita"));
		assertThat(jobs(order)).singleElement().satisfies(j -> assertThat(j.status()).isEqualTo(PrintJob.Status.PRINTED));
		assertThat(monitor.status(id).state()).isEqualTo(PrinterState.READY);
	}

	@Test
	void paperEndWaitsAndPrintsAfterThePaperIsChanged() throws Exception {
		long id = escposPrinter("Kitchen");
		long pizza = item("Pizza", "Margherita", Station.KITCHEN);
		assign(id, "Pizza");
		kitchen.n4 = 0x72;
		long order = sendOrder(waiterToken(), "12", line(pizza, 1));

		worker.deliverDue();
		assertThat(jobs(order).get(0).status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(jobs(order).get(0).waitingReason()).isEqualTo("paper end");
		assertThat(monitor.status(id).state()).isEqualTo(PrinterState.PAPER_END);

		kitchen.n4 = 0x12;
		clock.advance(Duration.ofSeconds(30));
		worker.deliverDue();
		assertThat(jobs(order).get(0).status()).isEqualTo(PrintJob.Status.PRINTED);
		assertThat(kitchen.awaitJobs(1)).hasSize(1);
	}

	@Test
	void idlePrinterWithCoverOpenShowsCoverOpenAfterOneCheck() throws Exception {
		long id = escposPrinter("Bar");
		kitchen.n1 = 0x1A;
		kitchen.n2 = 0x16;

		monitor.checkDueNow();

		assertThat(monitor.status(id).state()).isEqualTo(PrinterState.COVER_OPEN);
		as(adminToken(), get("/admin/printers")).andExpect(jsonPath("$.printers[0].status").value("cover open"));
		assertThat(kitchen.jobs).isEmpty();
	}

	@Test
	void testPrintGoesToTheEscposPrinter() throws Exception {
		long id = escposPrinter("Bar");

		as(adminToken(), post("/admin/printers/" + id + "/test")).andExpect(jsonPath("$.success").value(true));

		assertThat(kitchen.texts()).singleElement().satisfies(t -> assertThat(t).contains("Test print", "Bar"));
	}

}
