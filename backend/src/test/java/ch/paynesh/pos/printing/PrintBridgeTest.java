package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.nio.charset.Charset;
import java.time.Duration;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.web.servlet.ResultActions;

import com.jayway.jsonpath.JsonPath;

import ch.paynesh.pos.common.IdempotencyFilter;

/** Spec print-bridge (change add-escpos-printers, tasks 4.1 to 4.6). */
@TestPropertySource(properties = "pos.printing.bridge-test-timeout=2s")
class PrintBridgeTest extends PrintingTestSupport {

	private static final Charset CP850 = Charset.forName("IBM850");

	@Autowired
	private BridgeJobs bridgeJobs;

	@Autowired
	private PrinterStatusMonitor monitor;

	private String admin;

	private String waiter;

	private long pizza;

	@BeforeEach
	void setUp() throws Exception {
		admin = adminToken();
		waiter = waiterToken();
		pizza = item("Pizza", "Margherita", Station.KITCHEN);
	}

	/** Adds the USB printer "Counter" for "Pizza" and returns its id and bridge token. */
	private Map.Entry<Long, String> counter() throws Exception {
		String body = postJson(admin, "/admin/printers", """
				{"name":"Counter","connection":"usb","printsTickets":true,"categoryIds":[%d],
				 "usb":{"vendorId":14076,"productId":32770}}""".formatted(category("Pizza")))
			.andExpect(status().isCreated())
			.andExpect(jsonPath("$.bridgeToken").isString())
			.andReturn()
			.getResponse()
			.getContentAsString();
		return Map.entry(((Number) JsonPath.read(body, "$.id")).longValue(), JsonPath.read(body, "$.bridgeToken"));
	}

	private long category(String name) {
		return menu.findAllCategories().stream().filter(c -> c.name().equals(name)).findFirst().orElseThrow().id();
	}

	private ResultActions poll(String token, String status) throws Exception {
		return mvc.perform(post("/bridge/poll").header(HttpHeaders.AUTHORIZATION, "Bridge " + token)
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("status", status)));
	}

	private String pollBody(String token, String status) throws Exception {
		return poll(token, status).andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
	}

	private ResultActions result(String token, long jobId, int attempt, String outcome, String reason)
			throws Exception {
		return mvc.perform(post("/bridge/jobs/" + jobId + "/result").header(HttpHeaders.AUTHORIZATION, "Bridge " + token)
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("attempt", attempt, "outcome", outcome, "reason", reason)));
	}

	private static String text(String pollBody, String path) {
		return new String(Base64.getDecoder().decode((String) JsonPath.read(pollBody, path)), CP850);
	}

	private PrintJob job(long orderId) {
		return jobs(orderId).get(0);
	}

	// --- 4.1 pairing

	@Test
	void tokenIsOnlyInTheCreateAndPairAnswersAndPairingAgainEndsTheOldDevice() throws Exception {
		var counter = counter();
		String first = counter.getValue();
		poll(first, "ready").andExpect(status().isOk());

		as(admin, get("/admin/printers")).andExpect(jsonPath("$.printers[0].bridgeToken").doesNotExist());
		as(admin, put("/admin/printers/" + counter.getKey()).contentType(MediaType.APPLICATION_JSON)
			.content(json("name", "Counter", "printsTickets", true))).andExpect(status().isOk())
			.andExpect(jsonPath("$.bridgeToken").doesNotExist())
			.andExpect(jsonPath("$.connection").value("usb"));
		poll(first, "ready").andExpect(status().isOk());

		String second = JsonPath.read(as(admin, post("/admin/printers/" + counter.getKey() + "/pair")
			.contentType(MediaType.APPLICATION_JSON)
			.content("{\"usb\":{\"vendorId\":14076,\"productId\":32770,\"serial\":\"B2\"}}")).andExpect(status().isOk())
			.andExpect(jsonPath("$.usb.serial").value("B2"))
			.andReturn()
			.getResponse()
			.getContentAsString(), "$.bridgeToken");

		assertThat(second).isNotEqualTo(first);
		poll(first, "ready").andExpect(status().isUnauthorized());
		poll(second, "ready").andExpect(status().isOk());
		assertThat(jdbc.sql("SELECT bridge_token_hash FROM printer").query(String.class).single())
			.isEqualTo(BridgeTokens.hash(second))
			.doesNotContain(second);
	}

	@Test
	void onlyUsbPrintersArePairedAndDeletingEndsTheBridge() throws Exception {
		long kitchen = printer("Kitchen", OFFLINE, Station.KITCHEN);
		as(admin, post("/admin/printers/" + kitchen + "/pair")).andExpect(status().isConflict());
		as(waiter, post("/admin/printers/" + kitchen + "/pair")).andExpect(status().isForbidden());

		var counter = counter();
		as(admin, delete("/admin/printers/" + counter.getKey())).andExpect(status().isNoContent());

		poll(counter.getValue(), "ready").andExpect(status().isUnauthorized());
	}

	// --- 4.2 bridge access

	@Test
	void bridgeTokenReachesOnlyTheBridgeAndStaffCannotPoll() throws Exception {
		String token = counter().getValue();

		poll(token, "ready").andExpect(status().isOk());
		poll("wrong-token", "ready").andExpect(status().isUnauthorized());
		mvc.perform(get("/orders").header(HttpHeaders.AUTHORIZATION, "Bridge " + token))
			.andExpect(status().isForbidden());
		mvc.perform(get("/settings").header(HttpHeaders.AUTHORIZATION, "Bridge " + token))
			.andExpect(status().isForbidden());
		mvc.perform(get("/auth/me").header(HttpHeaders.AUTHORIZATION, "Bridge " + token))
			.andExpect(status().isForbidden());
		mvc.perform(get("/admin/printers").header(HttpHeaders.AUTHORIZATION, "Bridge " + token))
			.andExpect(status().isForbidden());
		postJson(admin, "/bridge/poll", "{}").andExpect(status().isForbidden());
		postJson(waiter, "/bridge/poll", "{}").andExpect(status().isForbidden());
	}

	// --- 4.3 job delivery

	@Test
	void twoOrdersPrintInOrderOneAtATime() throws Exception {
		String token = counter().getValue();
		long first = sendOrder(waiter, "1", line(pizza, 1));
		long second = sendOrder(waiter, "2", line(pizza, 2));

		String poll1 = pollBody(token, "ready");
		assertThat(text(poll1, "$.job.data")).contains("COUNTER 0001", "Table 1", "1 x Margherita");
		assertThat((Integer) JsonPath.read(poll1, "$.job.attempt")).isEqualTo(1);
		assertThat((Integer) JsonPath.read(poll1, "$.waiting")).isEqualTo(2);
		assertThat(job(first).status()).isEqualTo(PrintJob.Status.PRINTING);
		// The first is not reported yet: the bridge gets nothing else.
		assertThat(pollBody(token, "ready")).contains("\"job\":null");

		result(token, job(first).id(), 1, "PRINTED", null).andExpect(status().isNoContent());
		String poll3 = pollBody(token, "ready");
		assertThat(text(poll3, "$.job.data")).contains("COUNTER 0002", "2 x Margherita");
		result(token, job(second).id(), 1, "PRINTED", null).andExpect(status().isNoContent());

		assertThat(job(first).status()).isEqualTo(PrintJob.Status.PRINTED);
		assertThat(job(second).status()).isEqualTo(PrintJob.Status.PRINTED);
		assertThat(job(first).id()).isLessThan(job(second).id());
	}

	@Test
	void paperEndWaitsAndIsTakenAgainAfterThePause() throws Exception {
		String token = counter().getValue();
		long order = sendOrder(waiter, "1", line(pizza, 1));
		long jobId = ((Number) JsonPath.read(pollBody(token, "paper end"), "$.job.id")).longValue();

		result(token, jobId, 1, "NOT_SENT", "paper end").andExpect(status().isNoContent());

		assertThat(job(order).status()).isEqualTo(PrintJob.Status.PENDING);
		assertThat(job(order).waitingReason()).isEqualTo("paper end");
		assertThat(monitor.status(job(order).printerId()).state()).isEqualTo(PrinterState.PAPER_END);
		assertThat(pollBody(token, "paper end")).contains("\"job\":null");
		clock.advance(Duration.ofSeconds(3));
		String again = pollBody(token, "ready");
		assertThat((Integer) JsonPath.read(again, "$.job.attempt")).isEqualTo(2);
		result(token, jobId, 2, "PRINTED", null).andExpect(status().isNoContent());
		assertThat(job(order).status()).isEqualTo(PrintJob.Status.PRINTED);
	}

	@Test
	void unclearIsNeverSentAgainAndAStaleAttemptIsRejected() throws Exception {
		String token = counter().getValue();
		long order = sendOrder(waiter, "1", line(pizza, 1));
		long jobId = ((Number) JsonPath.read(pollBody(token, "ready"), "$.job.id")).longValue();

		result(token, jobId, 2, "PRINTED", null).andExpect(status().isConflict());
		result(token, jobId, 1, "UNCLEAR", "USB transfer failed").andExpect(status().isNoContent());
		result(token, jobId, 1, "PRINTED", null).andExpect(status().isConflict());

		assertThat(job(order).status()).isEqualTo(PrintJob.Status.UNCLEAR);
		assertThat(job(order).lastError()).startsWith("USB transfer failed").endsWith(EposClient.CHECK);
		clock.advance(Duration.ofMinutes(5));
		assertThat(pollBody(token, "ready")).contains("\"job\":null");
	}

	@Test
	void reprintPrintsMarkedReprint() throws Exception {
		String token = counter().getValue();
		long order = sendOrder(waiter, "1", line(pizza, 1));
		long jobId = ((Number) JsonPath.read(pollBody(token, "ready"), "$.job.id")).longValue();
		result(token, jobId, 1, "PRINTED", null);

		as(admin, post("/orders/" + order + "/tickets/" + jobId + "/reprint").header(IdempotencyFilter.HEADER, "r1"))
			.andExpect(status().isCreated());

		assertThat(text(pollBody(token, "ready"), "$.job.data")).contains("*** REPRINT ***", "COUNTER 0001");
	}

	@Test
	void networkWorkerLeavesUsbJobsToTheBridge() throws Exception {
		String token = counter().getValue();
		long order = sendOrder(waiter, "1", line(pizza, 1));

		worker.deliverDue();

		assertThat(job(order).attempts()).isZero();
		assertThat(pollBody(token, "ready")).contains("\"attempt\":1");
	}

	// --- 4.4 claim timeout

	@Test
	void jobWithoutResultBecomesUnclearAfter60Seconds() throws Exception {
		String token = counter().getValue();
		long order = sendOrder(waiter, "1", line(pizza, 1));
		pollBody(token, "ready");

		clock.advance(Duration.ofSeconds(59));
		bridgeJobs.expireClaims();
		assertThat(job(order).status()).isEqualTo(PrintJob.Status.PRINTING);

		clock.advance(Duration.ofSeconds(2));
		bridgeJobs.expireClaims();
		assertThat(job(order).status()).isEqualTo(PrintJob.Status.UNCLEAR);
		assertThat(job(order).lastError()).startsWith("print bridge stopped while printing");
	}

	@Test
	void serverRestartKeepsAYoungClaimForTheBridge() throws Exception {
		String token = counter().getValue();
		long order = sendOrder(waiter, "1", line(pizza, 1));
		long jobId = ((Number) JsonPath.read(pollBody(token, "ready"), "$.job.id")).longValue();

		clock.advance(Duration.ofSeconds(10));
		worker.recoverInterrupted();
		assertThat(job(order).status()).isEqualTo(PrintJob.Status.PRINTING);
		result(token, jobId, 1, "PRINTED", null).andExpect(status().isNoContent());

		long next = sendOrder(waiter, "2", line(pizza, 1));
		pollBody(token, "ready");
		clock.advance(Duration.ofSeconds(61));
		worker.recoverInterrupted();
		assertThat(job(next).status()).isEqualTo(PrintJob.Status.UNCLEAR);
	}

	// --- 4.5 status

	@Test
	void statusComesFromTheBridgeAndIsOfflineAfter15SecondsWithoutPoll() throws Exception {
		var counter = counter();
		long id = counter.getKey();
		createStation("station-counter", "5555", id);
		String station = login("station-counter", "5555");

		as(admin, get("/admin/printers")).andExpect(jsonPath("$.printers[0].status").value("offline"))
			.andExpect(jsonPath("$.printers[0].statusDetail").value("print bridge not connected"));

		poll(counter.getValue(), "paper near end");
		as(admin, get("/admin/printers")).andExpect(jsonPath("$.printers[0].status").value("paper near end"))
			.andExpect(jsonPath("$.printers[0].statusDetail").doesNotExist());
		as(station, get("/station/printers")).andExpect(jsonPath("$[0].status").value("paper near end"));

		clock.advance(Duration.ofSeconds(14));
		as(station, get("/station/printers")).andExpect(jsonPath("$[0].status").value("paper near end"));
		clock.advance(Duration.ofSeconds(2));
		as(station, get("/station/printers")).andExpect(jsonPath("$[0].status").value("offline"))
			.andExpect(jsonPath("$[0].statusDetail").value("print bridge not connected"));
		as(admin, get("/admin/printers")).andExpect(jsonPath("$.printers[0].status").value("offline"));
	}

	// --- 4.6 test print relay

	@Test
	void testPrintIsPrintedByTheBridgeWhileTheAdminWaits() throws Exception {
		String token = counter().getValue();
		long id = printerRepository.findAll().get(0).id();
		poll(token, "ready");

		CompletableFuture<String> answer = CompletableFuture.supplyAsync(() -> {
			try {
				return as(admin, post("/admin/printers/" + id + "/test")).andReturn().getResponse().getContentAsString();
			}
			catch (Exception ex) {
				throw new IllegalStateException(ex);
			}
		});
		String testId = null;
		String data = null;
		for (int i = 0; i < 100 && testId == null; i++) {
			String body = pollBody(token, "ready");
			if (JsonPath.read(body, "$.test") != null) {
				testId = JsonPath.read(body, "$.test.id");
				data = text(body, "$.test.data");
			}
			else {
				Thread.sleep(20);
			}
		}
		assertThat(data).contains("Test print", "Counter");
		mvc.perform(post("/bridge/tests/" + testId + "/result").header(HttpHeaders.AUTHORIZATION, "Bridge " + token)
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("outcome", "PRINTED"))).andExpect(status().isNoContent());

		String result = answer.get(5, TimeUnit.SECONDS);
		assertThat((Boolean) JsonPath.read(result, "$.success")).isTrue();
		// Handed out once only.
		assertThat(pollBody(token, "ready")).contains("\"test\":null");
	}

	@Test
	void testPrintWithoutBridgeOrWithoutAnswerFails() throws Exception {
		var counter = counter();
		long id = counter.getKey();

		as(admin, post("/admin/printers/" + id + "/test")).andExpect(jsonPath("$.success").value(false))
			.andExpect(jsonPath("$.error").value("print bridge not connected"));

		poll(counter.getValue(), "ready");
		as(admin, post("/admin/printers/" + id + "/test")).andExpect(jsonPath("$.success").value(false))
			.andExpect(jsonPath("$.error").value("no answer from print bridge"));
	}

}
