package ch.paynesh.pos.printing;

import java.util.Locale;

import com.fasterxml.jackson.annotation.JsonCreator;
import com.fasterxml.jackson.annotation.JsonValue;

import ch.paynesh.pos.common.ApiException;

/**
 * A receipt printer (change add-escpos-printers, design D1). {@code connection} says how it is reached: an Epson
 * printer over ePOS-Print at {@code address} (a host or IP, optionally with port, or a full {@code http(s)://} base
 * URL) with {@code deviceId}; an ESC/POS printer over raw TCP at {@code address} and {@code port}; or a USB printer
 * on a device, identified by {@code usb} and printed through that device's print bridge ({@code address} is null).
 * {@code printsTickets} means it prints the lines of the categories assigned to it, {@code printsReceipts} that it
 * prints invoice receipts (change printer-category-routing, design D1).
 */
public record Printer(long id, String name, String address, String deviceId, boolean printsTickets,
		boolean printsReceipts, boolean active, Connection connection, Integer port, PaperWidth paperWidth,
		UsbIdentity usb) {

	/** The raw TCP port of ESC/POS network printers unless configured otherwise. */
	public static final int DEFAULT_ESCPOS_PORT = 9100;

	/** An Epson ePOS-Print printer on 80 mm paper, as all printers were before connections existed. */
	public Printer(long id, String name, String address, String deviceId, boolean printsTickets, boolean printsReceipts,
			boolean active) {
		this(id, name, address, deviceId, printsTickets, printsReceipts, active, Connection.EPOS, null, PaperWidth.MM80,
				null);
	}

	public enum Connection {

		EPOS, ESCPOS, USB;

		@JsonValue
		public String dbValue() {
			return name().toLowerCase(Locale.ROOT);
		}

		@JsonCreator
		public static Connection parse(String value) {
			if (value == null) {
				return null;
			}
			for (Connection c : values()) {
				if (c.dbValue().equals(value)) {
					return c;
				}
			}
			throw ApiException.validation("connection", "Choose epos, escpos, or usb");
		}

	}

	/** The paper roll: how many characters fit on a row and how wide the logo may be (design D2). */
	public enum PaperWidth {

		MM80(80, 48, 384), MM58(58, 32, 256);

		private final int mm;

		private final int columns;

		private final int maxImageDots;

		PaperWidth(int mm, int columns, int maxImageDots) {
			this.mm = mm;
			this.columns = columns;
			this.maxImageDots = maxImageDots;
		}

		@JsonValue
		public int mm() {
			return mm;
		}

		/** Characters per row at normal size; large text fits half of it. */
		public int columns() {
			return columns;
		}

		/** The widest image in dots. */
		public int maxImageDots() {
			return maxImageDots;
		}

		@JsonCreator
		public static PaperWidth of(Integer mm) {
			if (mm == null) {
				return null;
			}
			for (PaperWidth w : values()) {
				if (w.mm == mm) {
					return w;
				}
			}
			throw ApiException.validation("paperWidth", "Choose 80 or 58 mm");
		}

	}

	/** A USB printer as the device sees it; {@code serial} may be null on printers without one. */
	public record UsbIdentity(int vendorId, int productId, String serial) {
	}

	/** The TCP port of an ESC/POS network printer. */
	public int escposPort() {
		return port == null ? DEFAULT_ESCPOS_PORT : port;
	}

	/** Whether the server reaches this printer over the network itself (not through a print bridge). */
	public boolean networked() {
		return connection != Connection.USB;
	}

	/**
	 * An address without scheme, trailing slash, and default port, in lower case, for comparing (change
	 * redirect-open-tickets, design D3). Null for a printer without address (USB).
	 */
	static String host(String address) {
		if (address == null) {
			return null;
		}
		String a = address.trim().toLowerCase(Locale.ROOT).replaceFirst("^https?://", "");
		if (a.endsWith("/")) {
			a = a.substring(0, a.length() - 1);
		}
		return a.endsWith(":80") ? a.substring(0, a.length() - 3) : a;
	}

}
