package ch.paynesh.pos.menu;

import static org.hamcrest.Matchers.contains;
import static org.hamcrest.Matchers.hasItem;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;

import ch.paynesh.pos.settings.Template;

class WaiterMenuTest extends MenuTestSupport {

	private String waiter;

	private long pizzas;

	private long drinks;

	@BeforeEach
	void setUp() throws Exception {
		admin = adminToken();
		waiter = waiterToken();
		drinks = createCategory("Drinks");
		pizzas = createCategory("Pizzas");
		createCategory("Empty");
		createItem(drinks, "Cola", "4.50");
		createItem(drinks, "Beer", "6.00");
		createItem(pizzas, "Margherita", "18.00");
	}

	@Test
	void showsActiveItemsGroupedAndSorted() throws Exception {
		mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andExpect(status().isOk())
			.andExpect(jsonPath("$.categories[*].name", contains("Drinks", "Pizzas")))
			.andExpect(jsonPath("$.categories[0].items[*].name", contains("Cola", "Beer")))
			.andExpect(jsonPath("$.categories[0].items[0].type").doesNotExist())
			.andExpect(jsonPath("$.categories[0].items[0].price").value("4.50"))
			.andExpect(jsonPath("$.categories[1].items[0].imageUrl").doesNotExist());
	}

	@Test
	void deactivatedItemIsMissing() throws Exception {
		long tiramisu = createItem(pizzas, "Tiramisu", "9.00");
		mvc.perform(put("/admin/items/" + tiramisu).header(HttpHeaders.AUTHORIZATION, bearer(admin))
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("categoryId", pizzas, "name", "Tiramisu", "price", "9.00", "active", false)));

		mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andExpect(jsonPath("$.categories[1].items[*].name", contains("Margherita")));
	}

	@Test
	void unchangedMenuAnswers304() throws Exception {
		String etag = mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andExpect(header().exists(HttpHeaders.ETAG))
			.andReturn()
			.getResponse()
			.getHeader(HttpHeaders.ETAG);

		mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter))
			.header(HttpHeaders.IF_NONE_MATCH, etag)).andExpect(status().isNotModified());
	}

	@Test
	void changedMenuGetsANewEtag() throws Exception {
		String before = mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andReturn()
			.getResponse()
			.getHeader(HttpHeaders.ETAG);
		createItem(pizzas, "Funghi", "20.00");

		String after = mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter))
			.header(HttpHeaders.IF_NONE_MATCH, before))
			.andExpect(status().isOk())
			.andReturn()
			.getResponse()
			.getHeader(HttpHeaders.ETAG);
		assertThat(after).isNotEqualTo(before);
	}

	@Test
	void menuReturnsTheChosenFillColor() throws Exception {
		long lager = createItem(drinks, "Lager", "6.00");
		mvc.perform(put("/admin/items/" + lager).header(HttpHeaders.AUTHORIZATION, bearer(admin))
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("categoryId", drinks, "name", "Lager", "price", "6.00", "fillColor", 4)))
			.andExpect(status().isOk());

		mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andExpect(jsonPath("$.categories[0].items[2].name").value("Lager"))
			.andExpect(jsonPath("$.categories[0].items[2].fillColor").value(4))
			.andExpect(jsonPath("$.categories[0].items[0].fillColor").doesNotExist());
	}

	@Test
	void menuRequiresLogin() throws Exception {
		mvc.perform(get("/menu")).andExpect(status().isUnauthorized());
	}

	@Test
	void servicesAreShownNextToOtherItemsWithDurationAndVatRate() throws Exception {
		settingsService.applyTemplate(Template.SALON);
		long face = createCategory("Face");
		mvc.perform(post("/admin/items").header(HttpHeaders.AUTHORIZATION, bearer(admin))
			.contentType(MediaType.APPLICATION_JSON)
			.content(json("categoryId", face, "name", "Facial", "price", "120.00", "durationMin",
					60)))
			.andExpect(status().isCreated());
		mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andExpect(status().isOk())
			.andExpect(jsonPath("$.categories[*].name", hasItem("Face")))
			.andExpect(jsonPath("$.categories[?(@.name == 'Face')].items[0].name", contains("Facial")))
			.andExpect(jsonPath("$.categories[?(@.name == 'Face')].items[0].durationMin", contains(60)))
			.andExpect(jsonPath("$.categories[?(@.name == 'Face')].items[0].vatRate", contains("8.1")));
	}

	@Test
	void eventMenuShowsVatRateAndNoDuration() throws Exception {
		mvc.perform(get("/menu").header(HttpHeaders.AUTHORIZATION, bearer(waiter)))
			.andExpect(jsonPath("$.categories[0].items[0].vatRate").value("8.1"))
			.andExpect(jsonPath("$.categories[0].items[0].durationMin").doesNotExist());
	}

}
