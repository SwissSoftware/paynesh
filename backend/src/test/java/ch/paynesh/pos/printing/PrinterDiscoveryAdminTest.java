package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.hamcrest.Matchers.contains;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.time.Duration;
import java.util.List;
import java.util.concurrent.CompletableFuture;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.ResultActions;

import ch.paynesh.pos.support.FakeEposPrinter;

/**
 * Spec ticket-printing, "Find printers in the network", "Network searched for printers", "Configured printers are
 * always checked", and "Check a single printer address".
 */
class PrinterDiscoveryAdminTest extends PrintingTestSupport {

	private String admin;

	@BeforeEach
	void login() throws Exception {
		admin = adminToken();
	}

	private ResultActions discover(String token, String body, String forwardedFor) throws Exception {
		var request = post("/admin/printers/discover").contentType(MediaType.APPLICATION_JSON).content(body);
		if (forwardedFor != null) {
			request.header("X-Forwarded-For", forwardedFor);
		}
		return as(token, request);
	}

	@Test
	void listsReadyOffAndConfiguredPrintersOfTheAdminsNetworkInOrder() throws Exception {
		FakeEposPrinter ready = fakePrinter();
		FakeEposPrinter off = fakePrinter();
		off.eposOff(true);
		FakeEposPrinter bar = fakePrinter();
		postJson(admin, "/admin/printers", json("name", "Bar", "address", "http://" + bar.address() + "/",
				"printsTickets", false)).andExpect(status().isCreated());
		discoveryTargets.set("192.168.1", List.of(ready.address(), off.address(), "127.0.0.1:1", bar.address()));

		discover(admin, "{}", "192.168.1.23").andExpect(status().isOk())
			.andExpect(jsonPath("$.network").value("192.168.1"))
			.andExpect(jsonPath("$.kind").value("NETWORK"))
			.andExpect(jsonPath("$.retried").value(0))
			.andExpect(jsonPath("$.durationMs").isNumber())
			.andExpect(jsonPath("$.printers[*].address").value(contains(ready.address(), off.address(), bar.address())))
			.andExpect(jsonPath("$.printers[*].state").value(contains("READY", "EPOS_OFF", "READY")))
			.andExpect(jsonPath("$.printers[0].configuredPrinter").isEmpty())
			.andExpect(jsonPath("$.printers[2].configuredPrinter.name").value("Bar"));

		assertThat(ready.printedTickets()).allSatisfy(t -> assertThat(t).doesNotContain("<text").doesNotContain("<cut"));
	}

	@Test
	void anEnteredNetworkIsSearchedInsteadOfTheAdminsOne() throws Exception {
		discover(admin, json("network", "10.0.5"), "192.168.1.23").andExpect(status().isOk())
			.andExpect(jsonPath("$.network").value("10.0.5"))
			.andExpect(jsonPath("$.printers").isEmpty());

		assertThat(discoveryTargets.searched).containsExactly("10.0.5");
	}

	@Test
	void aPublicNetworkOrAnUnknownDeviceNetworkSearchesNothing() throws Exception {
		discover(admin, json("network", "8.8.8"), "192.168.1.23").andExpect(status().isBadRequest())
			.andExpect(jsonPath("$.errors.network").exists());
		// MockMvc connects from 127.0.0.1, like the app on the server itself; this server has no network to offer.
		discover(admin, "{}", null).andExpect(status().isBadRequest())
			.andExpect(jsonPath("$.errors.network").value("Enter the network to search, e.g. 192.168.1"));

		assertThat(discoveryTargets.searched).isEmpty();
	}

	@Test
	void configuredPrintersAreAlwaysCheckedAlsoOutsideTheNetwork() throws Exception {
		FakeEposPrinter found = fakePrinter();
		FakeEposPrinter kitchen = fakePrinter();
		postJson(admin, "/admin/printers", json("name", "Kitchen", "address", kitchen.address()))
			.andExpect(status().isCreated());
		postJson(admin, "/admin/printers", json("name", "Bar", "address", "127.0.0.1:1")).andExpect(status().isCreated());
		discoveryTargets.set("192.168.1", List.of(found.address()));

		discover(admin, "{}", "192.168.1.23").andExpect(status().isOk())
			.andExpect(jsonPath("$.printers[*].address")
				.value(contains(found.address(), "127.0.0.1:1", kitchen.address())))
			.andExpect(jsonPath("$.printers[*].state").value(contains("READY", "NO_ANSWER", "READY")))
			.andExpect(jsonPath("$.printers[0].configuredPrinter").isEmpty())
			.andExpect(jsonPath("$.printers[1].configuredPrinter.name").value("Bar"))
			.andExpect(jsonPath("$.printers[1].reason").value("no connection"))
			.andExpect(jsonPath("$.printers[2].configuredPrinter.name").value("Kitchen"))
			.andExpect(jsonPath("$.printers[2].reason").isEmpty());
	}

	@Test
	void aSingleAddressIsCheckedAndExplained() throws Exception {
		FakeEposPrinter ready = fakePrinter();
		discoveryTargets.set("192.168.1.107", List.of(ready.address()));

		discover(admin, json("network", "192.168.1.107"), "192.168.1.23").andExpect(status().isOk())
			.andExpect(jsonPath("$.network").value("192.168.1.107"))
			.andExpect(jsonPath("$.kind").value("ADDRESS"))
			.andExpect(jsonPath("$.printers[*].state").value(contains("READY")));

		// Nothing at the address.
		discover(admin, json("network", "192.168.1.199"), "192.168.1.23").andExpect(status().isOk())
			.andExpect(jsonPath("$.printers[*].state").value(contains("NO_ANSWER")))
			.andExpect(jsonPath("$.printers[0].reason").value("no connection"));

		// Another device's web server.
		com.sun.net.httpserver.HttpServer router = com.sun.net.httpserver.HttpServer
			.create(new java.net.InetSocketAddress("127.0.0.1", 0), 0);
		router.createContext("/", exchange -> {
			exchange.getRequestBody().readAllBytes();
			exchange.sendResponseHeaders(200, -1);
			exchange.close();
		});
		router.start();
		try {
			discoveryTargets.set("192.168.1.1", List.of("127.0.0.1:" + router.getAddress().getPort()));
			discover(admin, json("network", "192.168.1.1"), "192.168.1.23").andExpect(status().isOk())
				.andExpect(jsonPath("$.printers[*].state").value(contains("NOT_EPSON")))
				.andExpect(jsonPath("$.printers[0].reason").value("not an Epson printer"));
		}
		finally {
			router.stop(0);
		}

		discover(admin, json("network", "8.8.8.8"), "192.168.1.23").andExpect(status().isBadRequest())
			.andExpect(jsonPath("$.errors.network").exists());
		assertThat(discoveryTargets.searched).containsExactly("192.168.1.107", "192.168.1.199", "192.168.1.1");
	}

	@Test
	void onTheServerItselfItsOwnNetworkIsSearched() throws Exception {
		localNetworks.set(List.of("192.168.1"));

		discover(admin, "{}", null).andExpect(status().isOk()).andExpect(jsonPath("$.network").value("192.168.1"));

		localNetworks.set(List.of("192.168.1", "10.0.5"));
		discover(admin, "{}", null).andExpect(status().isBadRequest())
			.andExpect(jsonPath("$.errors.network").value("Enter the network to search, e.g. 192.168.1 or 10.0.5"))
			.andExpect(jsonPath("$.networks").value(contains("192.168.1", "10.0.5")));

		assertThat(discoveryTargets.searched).containsExactly("192.168.1");
	}

	@Test
	void onlyOneSearchRunsAtATime() throws Exception {
		FakeEposPrinter slow = fakePrinter();
		slow.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofMillis(1500)));
		discoveryTargets.set("192.168.1", List.of(slow.address()));

		var first = CompletableFuture.supplyAsync(() -> {
			try {
				return discover(admin, "{}", "192.168.1.23").andReturn().getResponse().getStatus();
			}
			catch (Exception ex) {
				throw new IllegalStateException(ex);
			}
		});
		while (slow.requests.isEmpty()) {
			Thread.sleep(10);
		}
		discover(admin, "{}", "192.168.1.23").andExpect(status().isConflict());

		assertThat(first.get()).isEqualTo(200);
	}

	@Test
	void onlyAdminsSearch() throws Exception {
		discover(waiterToken(), "{}", "192.168.1.23").andExpect(status().isForbidden());
		mvc.perform(post("/admin/printers/discover").contentType(MediaType.APPLICATION_JSON).content("{}"))
			.andExpect(status().isUnauthorized());

		assertThat(discoveryTargets.searched).isEmpty();
	}

	@Test
	void configuredAddressesAreComparedWithoutSchemeSlashAndPort80() {
		assertThat(Printer.host("http://192.168.1.50/")).isEqualTo("192.168.1.50");
		assertThat(Printer.host(" 192.168.1.50:80 ")).isEqualTo("192.168.1.50");
		assertThat(Printer.host("192.168.1.50:8080")).isEqualTo("192.168.1.50:8080");
	}

	// --- ESC/POS printers (change add-escpos-printers, design D11)

	@Test
	void escposPrinterIsFoundOnPort9100AndAnEpsonPrinterIsListedOnce() throws Exception {
		try (var escpos = new ch.paynesh.pos.support.FakeEscPosPrinter();
				var epsonRaw = new ch.paynesh.pos.support.FakeEscPosPrinter();
				var configured = new ch.paynesh.pos.support.FakeEscPosPrinter()) {
			FakeEposPrinter epson = fakePrinter();
			// HTTP refused on port 1/2, ESC/POS answers on the mapped ports.
			discoveryTargets.escpos("127.0.0.1:1", escpos.port());
			discoveryTargets.escpos(epson.address(), epsonRaw.port());
			discoveryTargets.escpos("127.0.0.1:2", configured.port());
			postJson(admin, "/admin/printers", json("name", "Bar", "address", "127.0.0.1:2", "connection", "escpos"))
				.andExpect(status().isCreated());
			discoveryTargets.set("192.168.1", List.of("127.0.0.1:1", epson.address(), "127.0.0.1:2", "127.0.0.1:3"));

			discover(admin, "{}", "192.168.1.23").andExpect(status().isOk())
				.andExpect(jsonPath("$.printers[*].address")
					.value(contains("127.0.0.1:1", epson.address(), "127.0.0.1:2")))
				.andExpect(jsonPath("$.printers[*].state").value(contains("ESCPOS_READY", "READY", "ESCPOS_READY")))
				.andExpect(jsonPath("$.printers[0].configuredPrinter").isEmpty())
				.andExpect(jsonPath("$.printers[2].configuredPrinter.name").value("Bar"));

			assertThat(escpos.jobs).isEmpty();
			assertThat(escpos.statusRequests).containsExactly(1);
		}
	}

}
