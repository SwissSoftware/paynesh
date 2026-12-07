package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.util.List;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.context.ApplicationContext;
import org.springframework.http.MediaType;
import org.springframework.test.context.TestPropertySource;

import ch.paynesh.pos.support.FakeEposPrinter;

/**
 * Spec ticket-printing, "Direct printing only in the restaurant network", for a hosted installation. The scheduler is
 * allowed here ({@code worker-enabled=true}, fast poll), so only {@code pos.printing.direct=false} keeps it away.
 */
@TestPropertySource(properties = { "pos.printing.direct=false", "pos.printing.worker-enabled=true",
		"pos.printing.poll-interval=50ms", "pos.printing.status-interval=50ms",
		"pos.printing.bridge-test-timeout=500ms" })
class HostedPrintingTest extends PrintingTestSupport {

	@Autowired
	private ApplicationContext context;

	private String admin;

	@BeforeEach
	void login() throws Exception {
		admin = adminToken();
	}

	@Test
	void anOrderKeepsItsTicketQueuedAndNothingIsSentToThePrinter() throws Exception {
		FakeEposPrinter kitchen = fakePrinter();
		printer("Kitchen", kitchen.address(), Station.KITCHEN);
		long pizza = item("Pizzas", "Margherita", Station.KITCHEN);

		long id = sendOrder(waiterToken(), "12", line(pizza, 1));
		Thread.sleep(600);

		assertThat(context.getBeanNamesForType(PrintScheduler.class)).isEmpty();
		assertThat(job(id, Station.KITCHEN).status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(job(id, Station.KITCHEN).attempts()).isZero();
		assertThat(kitchen.requests).isEmpty();
		assertThat(kitchen.queries).isEmpty();
	}

	@Test
	void testPrintIsRejectedWithoutContactingThePrinter() throws Exception {
		FakeEposPrinter kitchen = fakePrinter();
		long id = printer("Kitchen", kitchen.address(), Station.KITCHEN);

		as(admin, post("/admin/printers/" + id + "/test")).andExpect(status().isConflict())
			.andExpect(jsonPath("$.detail").value(DirectPrinting.TEST_PRINT_OFF));

		assertThat(kitchen.requests).isEmpty();
	}

	@Test
	void printerSearchIsRejectedWithoutSearchingAnyNetwork() throws Exception {
		discoveryTargets.set("192.168.1", List.of(fakePrinter().address()));

		as(admin, post("/admin/printers/discover").contentType(MediaType.APPLICATION_JSON)
			.content(json("network", "192.168.1"))).andExpect(status().isConflict())
			.andExpect(jsonPath("$.detail").value(DirectPrinting.SEARCH_OFF));

		assertThat(discoveryTargets.searched).isEmpty();
	}

	@Test
	void thePrinterListTellsTheAppThatPrintingNeedsADeviceInTheRestaurant() throws Exception {
		as(admin, get("/admin/printers")).andExpect(status().isOk()).andExpect(jsonPath("$.directPrinting").value(false));
	}

	/** Change add-escpos-printers, task 3.4: ESC/POS network printers stay on-site only, like Epson printers. */
	@Test
	void escposPrinterIsNeitherSentToNorCheckedNorTestPrinted() throws Exception {
		try (var fake = new ch.paynesh.pos.support.FakeEscPosPrinter()) {
			long id = printerRepository.insert(new PrinterRepository.Fields("Bar", fake.host(), "local_printer", true,
					false, true, Printer.Connection.ESCPOS, fake.port(), Printer.PaperWidth.MM80, null));
			long cola = item("Drinks", "Cola", Station.BAR);
			assign(id, "Drinks");

			long order = sendOrder(waiterToken(), "12", line(cola, 1));
			Thread.sleep(600);
			as(admin, post("/admin/printers/" + id + "/test")).andExpect(status().isConflict())
				.andExpect(jsonPath("$.detail").value(DirectPrinting.TEST_PRINT_OFF));

			assertThat(jobs(order)).singleElement()
				.satisfies(j -> assertThat(j.status()).isEqualTo(PrintJob.Status.PENDING));
			assertThat(fake.statusRequests).isEmpty();
			assertThat(fake.jobs).isEmpty();
		}
	}

	/** Spec ticket-printing "USB printers print on hosted installations", scenario "USB printer on a hosted installation". */
	@Test
	void usbPrinterPrintsThroughItsBridgeAndCanBeTestPrinted() throws Exception {
		long pizza = item("Pizzas", "Margherita", Station.KITCHEN);
		String created = postJson(admin, "/admin/printers", """
				{"name":"Kitchen","connection":"usb","printsTickets":true,"usb":{"vendorId":1,"productId":2}}""")
			.andExpect(status().isCreated())
			.andReturn()
			.getResponse()
			.getContentAsString();
		long id = ((Number) com.jayway.jsonpath.JsonPath.read(created, "$.id")).longValue();
		String token = com.jayway.jsonpath.JsonPath.read(created, "$.bridgeToken");
		assign(id, "Pizzas");
		var bridge = org.springframework.http.HttpHeaders.AUTHORIZATION;

		long order = sendOrder(waiterToken(), "12", line(pizza, 1));
		String poll = mvc.perform(post("/bridge/poll").header(bridge, "Bridge " + token)
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("status", "ready"))).andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
		long jobId = ((Number) com.jayway.jsonpath.JsonPath.read(poll, "$.job.id")).longValue();
		mvc.perform(post("/bridge/jobs/" + jobId + "/result").header(bridge, "Bridge " + token)
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("attempt", 1, "outcome", "PRINTED"))).andExpect(status().isNoContent());

		assertThat(jobs(order)).singleElement()
			.satisfies(j -> assertThat(j.status()).isEqualTo(PrintJob.Status.PRINTED));
		// Not rejected as on network printers: the bridge prints it (here it is not polling, so it says so).
		as(admin, post("/admin/printers/" + id + "/test")).andExpect(status().isOk());
	}

}
