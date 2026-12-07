package ch.paynesh.pos.printing;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.locks.ReentrantLock;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

import ch.paynesh.pos.common.ApiException;

/**
 * Finds Epson printers by asking addresses for an empty ePOS-Print document, which prints nothing
 * (add-printer-discovery, design D1, D2). Unicast HTTP only, so it also works from the Docker bridge network.
 * Addresses that do not answer in time are asked a second time, more patiently (improve-printer-discovery, design D1).
 */
@Service
public class PrinterDiscovery {

	/**
	 * READY: ePOS-Print answers. EPOS_OFF: an Epson web server without ePOS-Print. ESCPOS_READY: no ePOS-Print, but
	 * ESC/POS status requests on port 9100 are answered (change add-escpos-printers, design D11). NO_ANSWER and
	 * NOT_EPSON are only reported for addresses that are always listed: configured printers and a single checked
	 * address.
	 */
	public enum State {

		READY, EPOS_OFF, ESCPOS_READY, NO_ANSWER, NOT_EPSON

	}

	/**
	 * {@code hint} explains an ePOS answer that was not a plain success, e.g. another device ID; {@code reason} why an
	 * always listed address is no usable printer. Both null otherwise.
	 */
	public record Found(String address, State state, String hint, String reason) {

		Found(String address, State state, String hint) {
			this(address, state, hint, null);
		}

	}

	/** {@code retried}: printers found only on the second, more patient attempt. */
	public record Result(long durationMs, int retried, List<Found> printers) {
	}

	/** How one pass probes: parallel probes, connect timeout, and request timeout. */
	record Pass(int parallel, Duration connect, Duration request) {
	}

	/**
	 * Pass 1 asks every address; pass 2 asks again those that timed out. Pass 2 starts at the latest at
	 * {@code secondPassBy} after the start, and the search ends at {@code deadline}.
	 */
	record Timing(Pass first, Pass second, Duration secondPassBy, Duration deadline) {
	}

	static final Timing TIMING = new Timing(new Pass(32, Duration.ofMillis(1000), Duration.ofSeconds(2)),
			new Pass(8, Duration.ofSeconds(3), Duration.ofSeconds(3)), Duration.ofSeconds(12), Duration.ofSeconds(15));

	/**
	 * Other addresses of the network are asked a second time only if at most this many timed out: where unused
	 * addresses time out instead of being refused, retrying them all would only make every search last the deadline
	 * (improve-printer-discovery, design D1).
	 */
	static final int RETRY_ALL_UP_TO = 16;

	/** The printer's own ePOS timeout; below the request timeouts so it answers in time. */
	static final int EPOS_TIMEOUT_MS = 1000;

	static final String NO_CONNECTION = "no connection";

	static final String NO_ANSWER_IN_TIME = "no answer in time";

	static final String NOT_EPSON = "not an Epson printer";

	/** What one probe of one address found. */
	enum Kind {

		FOUND, NOT_PRINTER, REFUSED, TIMED_OUT

	}

	record Outcome(Kind kind, State state, String hint) {

		static final Outcome NOT_PRINTER = new Outcome(Kind.NOT_PRINTER, null, null);

		static final Outcome REFUSED = new Outcome(Kind.REFUSED, null, null);

		static final Outcome TIMED_OUT = new Outcome(Kind.TIMED_OUT, null, null);

		static Outcome found(State state, String hint) {
			return new Outcome(Kind.FOUND, state, hint);
		}

	}

	private final DiscoveryTargets targets;

	private final Timing timing;

	private final HttpClient firstClient;

	private final HttpClient secondClient;

	private final ReentrantLock running = new ReentrantLock();

	@Autowired
	public PrinterDiscovery(DiscoveryTargets targets) {
		this(targets, TIMING);
	}

	PrinterDiscovery(DiscoveryTargets targets, Timing timing) {
		this.targets = targets;
		this.timing = timing;
		this.firstClient = EposClient.httpClient(timing.first().connect());
		this.secondClient = EposClient.httpClient(timing.second().connect());
	}

	/** Searches {@code network} (first three octets) and {@code configured}; only one search runs at a time. */
	public Result searchNetwork(String network, List<String> configured) {
		List<String> hosts = new ArrayList<>(targets.hosts(network));
		List<String> extra = configured.stream()
			.filter(h -> !hosts.contains(h))
			.filter(targets::allowed)
			.distinct()
			.sorted()
			.toList();
		hosts.addAll(extra);
		return search(hosts, Set.copyOf(configured));
	}

	/** Checks one address; it is always listed, with the reason when it is no usable printer. */
	public Result checkAddress(String address) {
		String host = targets.address(address);
		return search(List.of(host), Set.of(host));
	}

	private Result search(List<String> hosts, Set<String> alwaysListed) {
		if (!running.tryLock()) {
			throw ApiException.conflict("A search is already running");
		}
		try {
			long start = System.nanoTime();
			Map<String, Probed> outcomes = probeAll(hosts, alwaysListed, start);
			int retried = (int) outcomes.values().stream().filter(Probed::retried).count();
			List<Found> found = new ArrayList<>();
			outcomes.forEach((host, o) -> listed(host, o, alwaysListed.contains(host)).ifPresent(found::add));
			return new Result(Duration.ofNanos(System.nanoTime() - start).toMillis(), retried, found);
		}
		finally {
			running.unlock();
		}
	}

	private static Optional<Found> listed(String host, Probed o, boolean always) {
		return switch (o.kind()) {
			case FOUND -> Optional.of(new Found(host, o.state(), o.hint()));
			case NOT_PRINTER -> always ? Optional.of(new Found(host, State.NOT_EPSON, null, NOT_EPSON))
					: Optional.empty();
			case REFUSED -> always ? Optional.of(new Found(host, State.NO_ANSWER, null, NO_CONNECTION))
					: Optional.empty();
			case TIMED_OUT -> always ? Optional.of(new Found(host, State.NO_ANSWER, null, NO_ANSWER_IN_TIME))
					: Optional.empty();
		};
	}

	/** An outcome, and whether it came from the second pass. */
	private record Probed(Kind kind, State state, String hint, boolean retried) {
	}

	/** The printers among {@code hosts}, in the order of {@code hosts}, from a search started now. */
	List<Found> probeAll(List<String> hosts) {
		List<Found> found = new ArrayList<>();
		probeAll(hosts, Set.of(), System.nanoTime()).forEach((host, o) -> listed(host, o, false).ifPresent(found::add));
		return found;
	}

	/**
	 * Every host's outcome in the order of {@code hosts}: pass 1 for all; pass 2 for the {@code alwaysListed} hosts
	 * that timed out, and for the other timed out hosts if they are few.
	 */
	private Map<String, Probed> probeAll(List<String> hosts, Set<String> alwaysListed, long start) {
		Map<String, Probed> result = new LinkedHashMap<>();
		long secondBy = start + timing.secondPassBy().toNanos();
		Map<String, Outcome> first = pass(hosts, timing.first(), firstClient, secondBy);
		first.forEach((host, o) -> result.put(host, new Probed(o.kind(), o.state(), o.hint(), false)));
		List<String> timedOut = hosts.stream().filter(h -> first.get(h).kind() == Kind.TIMED_OUT).toList();
		boolean retryAll = timedOut.stream().filter(h -> !alwaysListed.contains(h)).count() <= RETRY_ALL_UP_TO;
		List<String> again = timedOut.stream().filter(h -> retryAll || alwaysListed.contains(h)).toList();
		if (!again.isEmpty()) {
			pass(again, timing.second(), secondClient, start + timing.deadline().toNanos()).forEach((host, o) -> {
				if (o.kind() != Kind.TIMED_OUT) {
					result.put(host, new Probed(o.kind(), o.state(), o.hint(), o.kind() == Kind.FOUND));
				}
			});
		}
		return result;
	}

	/** Probes {@code hosts} in parallel; probes still running at {@code deadline} (nanoTime) count as timed out. */
	private Map<String, Outcome> pass(List<String> hosts, Pass pass, HttpClient client, long deadline) {
		var limit = new Semaphore(pass.parallel());
		Map<String, Outcome> outcomes = new LinkedHashMap<>();
		ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor();
		try {
			List<Future<Outcome>> results = new ArrayList<>();
			for (String host : hosts) {
				results.add(executor.submit(() -> {
					limit.acquire();
					try {
						return probe(host, pass, client);
					}
					finally {
						limit.release();
					}
				}));
			}
			for (int i = 0; i < hosts.size(); i++) {
				Future<Outcome> result = results.get(i);
				Outcome outcome;
				try {
					outcome = result.get(Math.max(0, deadline - System.nanoTime()), TimeUnit.NANOSECONDS);
				}
				catch (TimeoutException ex) {
					result.cancel(true);
					outcome = Outcome.TIMED_OUT;
				}
				catch (ExecutionException ex) {
					// A probe that failed unexpectedly is simply not a printer.
					outcome = Outcome.NOT_PRINTER;
				}
				outcomes.put(hosts.get(i), outcome);
			}
		}
		catch (InterruptedException ex) {
			Thread.currentThread().interrupt();
			hosts.forEach(h -> outcomes.putIfAbsent(h, Outcome.TIMED_OUT));
		}
		finally {
			executor.shutdownNow();
		}
		return outcomes;
	}

	/**
	 * Probes ePOS-Print over HTTP and, at the same time, ESC/POS on port 9100, so a pass does not take longer. An
	 * Epson printer that answers both is listed once, by its ePOS-Print state (design D11).
	 */
	Outcome probe(String host, Pass pass, HttpClient client) {
		var escpos = new java.util.concurrent.FutureTask<>(() -> answersEscPos(host, pass));
		Thread.startVirtualThread(escpos);
		try {
			Outcome epos = probeEpos(host, pass, client);
			if (epos.kind() == Kind.FOUND) {
				return epos;
			}
			try {
				return Boolean.TRUE.equals(escpos.get()) ? Outcome.found(State.ESCPOS_READY, null) : epos;
			}
			catch (ExecutionException ex) {
				return epos;
			}
			catch (InterruptedException ex) {
				Thread.currentThread().interrupt();
				return epos;
			}
		}
		finally {
			escpos.cancel(true);
		}
	}

	/** Whether port 9100 of {@code host} answers {@code DLE EOT 1} with a valid status byte; prints nothing. */
	private boolean answersEscPos(String host, Pass pass) {
		java.net.InetSocketAddress target = targets.escposAddress(host);
		try (var socket = new java.net.Socket()) {
			socket.connect(new java.net.InetSocketAddress(target.getHostString(), target.getPort()),
					(int) pass.connect().toMillis());
			socket.setSoTimeout((int) pass.request().toMillis());
			socket.getOutputStream().write(EscPosStatus.request(1));
			socket.getOutputStream().flush();
			int b = socket.getInputStream().read();
			return b >= 0 && EscPosStatus.valid(b);
		}
		catch (IOException | IllegalArgumentException ex) {
			return false;
		}
	}

	private Outcome probeEpos(String host, Pass pass, HttpClient client) {
		HttpResponse<String> response;
		try {
			response = client.send(HttpRequest
				.newBuilder(URI.create("http://" + host + "/cgi-bin/epos/service.cgi?devid=local_printer&timeout="
						+ EPOS_TIMEOUT_MS))
				.timeout(pass.request())
				.header("Content-Type", "text/xml; charset=utf-8")
				.header("SOAPAction", "\"\"")
				.POST(HttpRequest.BodyPublishers.ofString(EposClient.EMPTY_DOCUMENT, StandardCharsets.UTF_8))
				.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
		}
		catch (HttpTimeoutException ex) {
			// Includes HttpConnectTimeoutException: a printer waking from power saving can be this slow.
			return Outcome.TIMED_OUT;
		}
		catch (IOException | IllegalArgumentException ex) {
			// Refused, host down, no route: nothing at this address.
			return Outcome.REFUSED;
		}
		catch (InterruptedException ex) {
			Thread.currentThread().interrupt();
			return Outcome.TIMED_OUT;
		}
		if (response.statusCode() == 200) {
			PrintResult answer = EposClient.parse(response.body());
			if (answer instanceof PrintResult.Unclear(String error) && EposClient.NO_ANSWER.equals(error)) {
				// Not an ePOS answer: some other web server.
				return Outcome.NOT_PRINTER;
			}
			return Outcome.found(State.READY, hint(answer));
		}
		if (response.statusCode() == 404 && isEpsonWebServer(host, response, pass, client)) {
			return Outcome.found(State.EPOS_OFF, null);
		}
		return Outcome.NOT_PRINTER;
	}

	private static String hint(PrintResult answer) {
		if (answer instanceof PrintResult.Printed) {
			return null;
		}
		if (answer instanceof PrintResult.Failed(String error) && error.startsWith("device ID")) {
			return "The device ID is not local_printer; check it in the printer's web configuration";
		}
		return answer.error();
	}

	/**
	 * Whether the address runs Epson's web configuration. The 404 of the ePOS path does not always name the server,
	 * so the start page is checked as well (add-printer-discovery, design D1, Risks).
	 */
	private boolean isEpsonWebServer(String host, HttpResponse<String> notFound, Pass pass, HttpClient client) {
		if (mentionsEpson(notFound)) {
			return true;
		}
		try {
			HttpResponse<String> page = client.send(
					HttpRequest.newBuilder(URI.create("http://" + host + "/")).timeout(pass.request()).GET().build(),
					HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
			return mentionsEpson(page);
		}
		catch (IOException | IllegalArgumentException ex) {
			return false;
		}
		catch (InterruptedException ex) {
			Thread.currentThread().interrupt();
			return false;
		}
	}

	private static boolean mentionsEpson(HttpResponse<String> response) {
		String server = response.headers().firstValue("Server").orElse("");
		String location = response.headers().firstValue("Location").orElse("");
		String body = response.body() == null ? "" : response.body();
		return (server + " " + location + " " + body).toUpperCase(Locale.ROOT).contains("EPSON");
	}

}
