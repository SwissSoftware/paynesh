package ch.paynesh.pos.menu;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.util.List;

import org.junit.jupiter.api.Test;
import org.springframework.dao.DataIntegrityViolationException;

import ch.paynesh.pos.support.IntegrationTest;

class MenuSchemaTest extends IntegrationTest {

	@Test
	void tablesHaveExpectedColumns() {
		assertThat(columns("category")).contains("id", "name", "display_order");
		assertThat(columns("menu_item")).contains("id", "category_id", "name", "price_rappen",
				"description", "display_order", "active", "image_ref", "duration_min").doesNotContain("type");
	}

	@Test
	void itemFillColorIsANullableColumn() {
		assertThat(jdbc.sql("""
				SELECT data_type || ':' || is_nullable FROM information_schema.columns
				WHERE table_name = 'menu_item' AND column_name = 'fill_color'""").query(String.class).single())
			.isEqualTo("smallint:YES");
		long cat = category("Beer");
		item(cat, "Lager", 600);
		assertThat(jdbc.sql("SELECT fill_color FROM menu_item WHERE name = 'Lager'").query(Integer.class).optional())
			.isEmpty();
	}

	@Test
	void orderLinesKeepNoType() {
		assertThat(columns("order_line")).contains("name_snapshot", "category_snapshot")
			.doesNotContain("type_snapshot");
	}

	@Test
	void durationIsAllowedOnAnyItemWithinRange() {
		long cat = category("Food");
		jdbc.sql("INSERT INTO menu_item (category_id, name, price_rappen, duration_min) VALUES (?, 'Brunch', 3900, 90)")
			.param(cat)
			.update();
		assertThatThrownBy(() -> jdbc
			.sql("INSERT INTO menu_item (category_id, name, price_rappen, duration_min) VALUES (?, 'x', 100, 900)")
			.param(cat)
			.update()).isInstanceOf(DataIntegrityViolationException.class);
	}

	@Test
	void priceCannotBeNegative() {
		long cat = category("Drinks");
		assertThatThrownBy(() -> item(cat, "x", -1)).isInstanceOf(DataIntegrityViolationException.class);
	}

	@Test
	void categoryWithItemsCannotBeDeletedAtDbLevel() {
		long cat = category("Drinks");
		item(cat, "Cola", 450);
		assertThatThrownBy(() -> jdbc.sql("DELETE FROM category WHERE id = ?").param(cat).update())
			.isInstanceOf(DataIntegrityViolationException.class);
	}

	private long category(String name) {
		return jdbc.sql("INSERT INTO category (name) VALUES (?) RETURNING id").param(name).query(Long.class).single();
	}

	private void item(long categoryId, String name, int price) {
		jdbc.sql("INSERT INTO menu_item (category_id, name, price_rappen) VALUES (?, ?, ?)")
			.params(categoryId, name, price)
			.update();
	}

	private List<String> columns(String table) {
		return jdbc.sql("SELECT column_name FROM information_schema.columns WHERE table_name = ?")
			.param(table)
			.query(String.class)
			.list();
	}

}
