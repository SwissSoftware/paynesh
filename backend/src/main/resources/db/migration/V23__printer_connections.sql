-- Printer connections and paper width (change add-escpos-printers, design D1).

-- epos: Epson ePOS-Print over HTTP; escpos: raw ESC/POS over TCP (port, default 9100); usb: a USB printer on a
-- device, printed through that device's print bridge. Existing printers are Epson printers on 80 mm paper.
ALTER TABLE printer ADD COLUMN connection VARCHAR(6) NOT NULL DEFAULT 'epos'
    CHECK (connection IN ('epos', 'escpos', 'usb'));
ALTER TABLE printer ADD COLUMN port INTEGER CHECK (port BETWEEN 1 AND 65535);
ALTER TABLE printer ADD COLUMN paper_width SMALLINT NOT NULL DEFAULT 80 CHECK (paper_width IN (80, 58));

-- The USB printer a bridge looks for on its device (design D9); serial may be empty on cheap printers.
ALTER TABLE printer ADD COLUMN usb_vendor_id INTEGER CHECK (usb_vendor_id BETWEEN 0 AND 65535);
ALTER TABLE printer ADD COLUMN usb_product_id INTEGER CHECK (usb_product_id BETWEEN 0 AND 65535);
ALTER TABLE printer ADD COLUMN usb_serial VARCHAR(128);

-- SHA-256 (hex) of the paired device's bridge token (design D4); the token itself is never stored.
ALTER TABLE printer ADD COLUMN bridge_token_hash VARCHAR(64);
CREATE UNIQUE INDEX printer_bridge_token_uq ON printer (bridge_token_hash) WHERE bridge_token_hash IS NOT NULL;

-- A USB printer has no network address.
ALTER TABLE printer ALTER COLUMN address DROP NOT NULL;
ALTER TABLE printer ADD CONSTRAINT printer_address_required CHECK (connection = 'usb' OR address IS NOT NULL);

-- When a print bridge took the job (design D5), for the 60 s claim timeout.
ALTER TABLE print_job ADD COLUMN claimed_at TIMESTAMPTZ;
