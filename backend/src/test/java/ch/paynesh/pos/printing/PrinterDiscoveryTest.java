package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import com.sun.net.httpserver.HttpServer;

import ch.paynesh.pos.printing.PrinterDiscovery.Found;
import ch.paynesh.pos.printing.PrinterDiscovery.Kind;
import ch.paynesh.pos.printing.PrinterDiscovery.State;
import ch.paynesh.pos.support.FakeEposPrinter;

/**
 * How the printer search classifies the answers of each address (add-printer-discovery, design D1), and how it asks
 * slow addresses a second time (improve-printer-discovery, design D1).
 */
class PrinterDiscoveryTest {

	/** Pass 1 gives up after 300 ms, pass 2 waits 2 s; pass 2 starts by 3 s and the search ends by 5 s. */
	static final PrinterDiscovery.Timing FAST = new PrinterDiscovery.Timing(
			new PrinterDiscovery.Pass(32, Duration.ofMillis(300), Duration.ofMillis(300)),
			new PrinterDiscovery.Pass(8, Duration.ofSeconds(2), Duration.ofSeconds(2)), Duration.ofSeconds(3),
			Duration.ofSeconds(5));

	private final PrinterDiscovery discovery = new PrinterDiscovery(new DiscoveryTargets(), FAST);

	private final List<AutoCloseable> servers = new java.util.ArrayList<>();

	@AfterEach
	void stop() throws Exception {
		for (AutoCloseable s : servers) {
			s.close();
		}
	}

	private FakeEposPrinter printer() throws IOException {
		var fake = new FakeEposPrinter();
		servers.add(fake);
		return fake;
	}

	/** Some other device's web server: answers every path with {@code status} and an HTML page. */
	private String otherWebServer(int status) throws IOException {
		HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
		server.createContext("/", exchange -> {
			exchange.getRequestBody().readAllBytes();
			byte[] page = "<html><title>Router</title></html>".getBytes(StandardCharsets.UTF_8);
			exchange.sendResponseHeaders(status, page.length);
			try (OutputStream out = exchange.getResponseBody()) {
				out.write(page);
			}
		});
		server.start();
		servers.add(() -> server.stop(0));
		return "127.0.0.1:" + server.getAddress().getPort();
	}

	@Test
	void classifiesEveryKindOfAnswerAndKeepsTheOrder() throws Exception {
		var ready = printer();
		var otherDevice = printer();
		otherDevice.answer(FakeEposPrinter.response(false, "DeviceNotFound"));
		var eposOff = printer();
		eposOff.eposOff(true);
		String router = otherWebServer(200);
		String laptop = otherWebServer(404);

		List<Found> found = discovery.probeAll(List.of(ready.address(), router, otherDevice.address(), "127.0.0.1:1",
				eposOff.address(), laptop));

		assertThat(found).containsExactly(new Found(ready.address(), State.READY, null),
				new Found(otherDevice.address(), State.READY,
						"The device ID is not local_printer; check it in the printer's web configuration"),
				new Found(eposOff.address(), State.EPOS_OFF, null));
	}

	@Test
	void printsNothing() throws Exception {
		var ready = printer();

		discovery.probeAll(List.of(ready.address()));

		assertThat(ready.requests).singleElement().satisfies(r -> {
			assertThat(r).doesNotContain("<text").doesNotContain("<cut").doesNotContain("<feed");
			assertThat(r).contains("<epos-print");
		});
		assertThat(ready.queries).singleElement().asString().contains("devid=local_printer");
	}

	@Test
	void anUnusedNetworkIsSearchedQuickly() {
		// Nothing listens on these ports: every probe fails at once, in parallel.
		List<String> hosts = java.util.stream.IntStream.rangeClosed(1, 254).mapToObj(i -> "127.0.0.1:" + i).toList();
		long start = System.nanoTime();

		assertThat(discovery.probeAll(hosts)).isEmpty();
		assertThat((System.nanoTime() - start) / 1_000_000).isLessThan(5000);
	}

	@Test
	void theDefaultTimingStaysWithinFifteenSeconds() {
		assertThat(PrinterDiscovery.TIMING.deadline()).isEqualTo(Duration.ofSeconds(15));
		assertThat(PrinterDiscovery.TIMING.second().connect()).isEqualTo(Duration.ofSeconds(3));
		assertThat(PrinterDiscovery.TIMING.secondPassBy()).isLessThan(PrinterDiscovery.TIMING.deadline());
	}

	@Test
	void tellsATimeoutFromNothingAtTheAddress() throws Exception {
		var slow = printer();
		slow.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofMillis(800)));
		var pass = FAST.first();
		var client = EposClient.httpClient(pass.connect());

		assertThat(discovery.probe(slow.address(), pass, client).kind()).isEqualTo(Kind.TIMED_OUT);
		assertThat(discovery.probe("127.0.0.1:1", pass, client).kind()).isEqualTo(Kind.REFUSED);
		// The patient second pass waits for the printer.
		var second = FAST.second();
		assertThat(discovery.probe(slow.address(), second, EposClient.httpClient(second.connect())).kind())
			.isEqualTo(Kind.FOUND);
	}

	@Test
	void aSlowPrinterIsFoundOnTheSecondAttempt() throws Exception {
		var fast = printer();
		var slow = printer();
		// Slower than pass 1 allows, like a printer waking from power saving; the next request is answered at once.
		slow.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofMillis(800)));

		// No network hosts: only the two configured addresses are probed.
		var configuredOnly = new PrinterDiscovery(new ch.paynesh.pos.support.FakeDiscoveryTargets(), FAST);

		PrinterDiscovery.Result result = configuredOnly.searchNetwork("192.168.1",
				List.of(fast.address(), slow.address()));

		assertThat(result.printers()).extracting(Found::address).containsExactly(fast.address(), slow.address());
		assertThat(result.printers()).extracting(Found::state).containsOnly(State.READY);
		assertThat(result.retried()).isEqualTo(1);
	}

	@Test
	void manySlowNetworkAddressesAreNotAskedAgainButConfiguredPrintersAre() throws Exception {
		// Like a network where unused addresses time out: more than RETRY_ALL_UP_TO addresses are too slow for pass 1.
		List<String> slowNetwork = new java.util.ArrayList<>();
		for (int i = 0; i <= PrinterDiscovery.RETRY_ALL_UP_TO; i++) {
			var slow = printer();
			slow.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofMillis(800)));
			slowNetwork.add(slow.address());
		}
		var configured = printer();
		configured.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofMillis(800)));
		var targets = new ch.paynesh.pos.support.FakeDiscoveryTargets();
		targets.set("192.168.1", slowNetwork);

		PrinterDiscovery.Result result = new PrinterDiscovery(targets, FAST).searchNetwork("192.168.1",
				List.of(configured.address()));

		assertThat(result.printers()).singleElement()
			.isEqualTo(new Found(configured.address(), State.READY, null));
		assertThat(result.retried()).isEqualTo(1);
	}

	@Test
	void theSearchEndsAtTheDeadline() throws Exception {
		var hanging = printer();
		hanging.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofSeconds(3)));
		var short_ = new PrinterDiscovery(new DiscoveryTargets(),
				new PrinterDiscovery.Timing(new PrinterDiscovery.Pass(8, Duration.ofSeconds(5), Duration.ofSeconds(5)),
						new PrinterDiscovery.Pass(8, Duration.ofSeconds(5), Duration.ofSeconds(5)),
						Duration.ofMillis(500), Duration.ofSeconds(1)));
		long start = System.nanoTime();

		PrinterDiscovery.Result result = short_.checkAddress(hanging.address());

		// Without the 1 s deadline the 5 s request timeout would wait for the 3 s answer.
		assertThat((System.nanoTime() - start) / 1_000_000).isLessThan(2000);
		assertThat(result.printers()).singleElement()
			.isEqualTo(new Found(hanging.address(), State.NO_ANSWER, null, PrinterDiscovery.NO_ANSWER_IN_TIME));
	}

	@Test
	void onlyPrivateConfiguredAddressesMayBeProbed() {
		var targets = new DiscoveryTargets();
		assertThat(targets.allowed("192.168.1.50")).isTrue();
		assertThat(targets.allowed("10.0.5.20:8080")).isTrue();
		assertThat(targets.allowed("8.8.8.8")).isFalse();
		assertThat(targets.allowed("127.0.0.1:9100")).isFalse();
		assertThat(targets.allowed("[fe80::1]")).isFalse();
		assertThat(targets.allowed("printer.invalid")).isFalse();
	}

	@Test
	void theDefaultTargetsAreTheWholeNetwork() {
		assertThat(new DiscoveryTargets().hosts("192.168.1")).hasSize(254)
			.startsWith("192.168.1.1", "192.168.1.2")
			.endsWith("192.168.1.254");
	}

	/** Change add-escpos-printers, design D11. */
	@Test
	void escposAnswerOnPort9100IsFoundUnlessEposAnswers() throws Exception {
		var targets = new ch.paynesh.pos.support.FakeDiscoveryTargets();
		var withTargets = new PrinterDiscovery(targets, FAST);
		try (var raw = new ch.paynesh.pos.support.FakeEscPosPrinter();
				var silent = new ch.paynesh.pos.support.FakeEscPosPrinter()) {
			silent.n1 = null;
			FakeEposPrinter epson = printer();
			targets.escpos("127.0.0.1:1", raw.port());
			targets.escpos("127.0.0.1:2", silent.port());
			targets.escpos(epson.address(), raw.port());
			var pass = FAST.first();
			var client = EposClient.httpClient(pass.connect());

			assertThat(withTargets.probe("127.0.0.1:1", pass, client).state()).isEqualTo(State.ESCPOS_READY);
			assertThat(withTargets.probe(epson.address(), pass, client).state()).isEqualTo(State.READY);
			assertThat(withTargets.probe("127.0.0.1:2", pass, client).kind()).isEqualTo(Kind.REFUSED);
			assertThat(withTargets.probe("127.0.0.1:3", pass, client).kind()).isEqualTo(Kind.REFUSED);
			assertThat(raw.jobs).isEmpty();
		}
	}

}
