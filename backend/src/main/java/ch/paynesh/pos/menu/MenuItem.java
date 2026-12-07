package ch.paynesh.pos.menu;

/**
 * {@code durationMin} is optional for any item; {@code vatRatePermille} is in tenths of a percent (81 = 8.1 %);
 * {@code fillColor} is an index into the tile palette, null = automatic.
 */
public record MenuItem(long id, long categoryId, String name, int priceRappen, String description,
		int displayOrder, boolean active, String imageRef, Integer durationMin, int vatRatePermille,
		Integer fillColor) {
}
