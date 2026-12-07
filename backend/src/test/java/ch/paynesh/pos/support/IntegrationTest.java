package ch.paynesh.pos.support;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import org.junit.jupiter.api.BeforeEach;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Import;
import org.springframework.context.annotation.Primary;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.web.servlet.MockMvc;

import com.jayway.jsonpath.JsonPath;

import ch.paynesh.pos.TestcontainersConfiguration;
import ch.paynesh.pos.auth.LoginAddressLimit;
import ch.paynesh.pos.auth.PinService;
import ch.paynesh.pos.printing.PrintJobs;
import ch.paynesh.pos.settings.SettingsService;
import ch.paynesh.pos.staff.Role;
import ch.paynesh.pos.staff.StaffRepository;

/**
 * Full application against PostgreSQL (Testcontainers), with empty tables, a controllable clock, and a ticket printing
 * hook that records what it is handed. The print worker does not run on its own; tests call it.
 */
@SpringBootTest(properties = { "pos.image-dir=target/test-images", "pos.printing.worker-enabled=false" })
@AutoConfigureMockMvc
@Import({ TestcontainersConfiguration.class, IntegrationTest.TestBeans.class })
public abstract class IntegrationTest {

	@TestConfiguration(proxyBeanMethods = false)
	static class TestBeans {

		@Bean
		@Primary
		MutableClock mutableClock() {
			return new MutableClock();
		}

		@Bean
		@Primary
		RecordingTicketPrinting recordingTicketPrinting(PrintJobs printJobs) {
			return new RecordingTicketPrinting(printJobs);
		}

		@Bean
		@Primary
		FakeDiscoveryTargets fakeDiscoveryTargets() {
			return new FakeDiscoveryTargets();
		}

		@Bean
		@Primary
		FakeLocalNetworks fakeLocalNetworks() {
			return new FakeLocalNetworks();
		}

	}

	@Autowired
	protected MockMvc mvc;

	@Autowired
	protected JdbcClient jdbc;

	@Autowired
	protected MutableClock clock;

	@Autowired
	protected StaffRepository staffRepository;

	@Autowired
	protected PinService pinService;

	@Autowired
	protected RecordingTicketPrinting printing;

	@Autowired
	protected SettingsService settingsService;

	@Autowired
	protected FakeDiscoveryTargets discoveryTargets;

	@Autowired
	protected FakeLocalNetworks localNetworks;

	@Autowired
	protected LoginAddressLimit loginAddressLimit;

	@BeforeEach
	void resetState() {
		jdbc.sql("DELETE FROM idempotency_key").update();
		jdbc.sql("DELETE FROM print_job").update();
		jdbc.sql("DELETE FROM order_line_printer").update();
		jdbc.sql("DELETE FROM printer").update();
		jdbc.sql("DELETE FROM invoice_payment").update();
		jdbc.sql("DELETE FROM invoice_vat").update();
		jdbc.sql("DELETE FROM invoice_line").update();
		jdbc.sql("DELETE FROM invoice").update();
		jdbc.sql("DELETE FROM invoice_counter").update();
		jdbc.sql("DELETE FROM order_line").update();
		jdbc.sql("DELETE FROM orders").update();
		jdbc.sql("DELETE FROM customer").update();
		jdbc.sql("""
				UPDATE installation_settings SET template = 'event', feature_tables = TRUE, feature_stations = TRUE,
				    feature_customers = FALSE, feature_invoices = FALSE, feature_sales_report = FALSE,
				    term_waiter = 'Waiter', term_items = 'Menu', term_send = 'Send', business_name = NULL, street = NULL,
				    postal_code = NULL, city = NULL, phone = NULL, email = NULL, website = NULL, iban = NULL,
				    account_holder = NULL, vat_enabled = FALSE, vat_uid = NULL, logo_ref = NULL,
				    logo_on_receipts = FALSE, logo_on_tickets = FALSE""").update();
		settingsService.clearCache();
		jdbc.sql("DELETE FROM dining_table").update();
		jdbc.sql("DELETE FROM table_group").update();
		jdbc.sql("DELETE FROM menu_item").update();
		jdbc.sql("DELETE FROM category").update();
		jdbc.sql("DELETE FROM session").update();
		jdbc.sql("DELETE FROM staff").update();
		clock.reset();
		printing.reset();
		discoveryTargets.reset();
		localNetworks.reset();
		loginAddressLimit.reset();
	}

	protected long createStaff(String username, Role role, String pin) {
		return staffRepository.insert(username, username + " Display", role, pinService.hash(pin));
	}

	protected String login(String username, String pin) throws Exception {
		String body = mvc.perform(post("/auth/login").contentType(MediaType.APPLICATION_JSON)
			.content(json("username", username, "pin", pin)))
			.andExpect(status().isOk())
			.andReturn()
			.getResponse()
			.getContentAsString();
		return JsonPath.read(body, "$.token");
	}

	/** Creates a station account that shows the given printers. */
	protected long createStation(String username, String pin, Long... printerIds) {
		long id = createStaff(username, Role.STATION, pin);
		staffRepository.setStationPrinters(id, java.util.List.of(printerIds));
		return id;
	}

	/** Creates an admin "boss" and returns a bearer token for it. */
	protected String adminToken() throws Exception {
		createStaff("boss", Role.ADMIN, "1111");
		return login("boss", "1111");
	}

	/** Creates a waiter "anna" and returns a bearer token for her. */
	protected String waiterToken() throws Exception {
		createStaff("anna", Role.WAITER, "4711");
		return login("anna", "4711");
	}

	protected static String bearer(String token) {
		return "Bearer " + token;
	}

	/** Builds a flat JSON object from key/value pairs; values are strings unless they are null, Boolean, or Number. */
	protected static String json(Object... keyValues) {
		var sb = new StringBuilder("{");
		for (int i = 0; i < keyValues.length; i += 2) {
			if (i > 0) {
				sb.append(',');
			}
			Object v = keyValues[i + 1];
			sb.append('"').append(keyValues[i]).append("\":");
			sb.append(v == null || v instanceof Boolean || v instanceof Number ? String.valueOf(v) : "\"" + v + "\"");
		}
		return sb.append('}').toString();
	}

}
