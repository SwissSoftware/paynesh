-- Optional fill colour of compact menu tiles (change mobile-menu-admin-tile-colors, design D3).
-- fill_color is an index into the app's itemFillColors palette (0-9); NULL means automatic by position.
-- The palette is append only, so stored indexes keep their colour.
ALTER TABLE menu_item ADD COLUMN fill_color SMALLINT NULL;
