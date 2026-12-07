package ch.paynesh.pos.invoice;

import java.time.ZoneId;
import java.time.format.DateTimeFormatter;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import ch.paynesh.pos.common.Money;
import ch.paynesh.pos.common.VatRates;
import ch.paynesh.pos.printing.Printer;
import ch.paynesh.pos.printing.Ticket;

/**
 * The invoice as a receipt on 80 or 58 mm paper (change add-escpos-printers, design D2), in German (spec ticket-printing, "Receipt content"; add-salon-mode design
 * D8). Rendered only from the stored invoice, so a copy shows exactly the same content plus its marker.
 */
@Component
public class ReceiptRenderer {

	/** Characters per line at normal size on 80 mm paper. */
	static final int WIDTH = Printer.PaperWidth.MM80.columns();

	private static final DateTimeFormatter DATE = DateTimeFormatter.ofPattern("dd.MM.yyyy");

	private final ZoneId zone;

	public ReceiptRenderer(@Value("${pos.time-zone}") ZoneId zone) {
		this.zone = zone;
	}

	/** The receipt on 80 mm paper. */
	public Ticket render(Invoice invoice, boolean copy) {
		return render(invoice, copy, Printer.PaperWidth.MM80);
	}

	/**
	 * {@code copy} adds "KOPIE"; a cancelled invoice is always marked "STORNIERT". No row is longer than the
	 * {@code paper}'s columns (large rows: half of them); longer texts continue on the next row.
	 */
	public Ticket render(Invoice invoice, boolean copy, Printer.PaperWidth paper) {
		var t = new Rows(Ticket.builder(paper));
		int width = paper.columns();
		if (copy) {
			t.large("*** KOPIE ***");
		}
		if (invoice.status() == Invoice.Status.CANCELLED) {
			t.large("*** STORNIERT ***");
		}
		Invoice.Business b = invoice.business();
		// The logo and the switch as they were at issue time (change add-business-logo, design D6).
		if (b.receiptLogo()) {
			t.image(b.logoRef());
		}
		t.large(b.name());
		t.normal(b.street());
		t.normal(b.postalCode() + " " + b.city());
		if (b.phone() != null) {
			t.normal("Tel. " + b.phone());
		}
		if (b.email() != null) {
			t.normal(b.email());
		}
		if (b.website() != null) {
			t.normal(b.website());
		}
		t.separator();
		t.large("Rechnung " + invoice.number());
		t.normal("Datum " + DATE.format(invoice.invoiceDate()));
		// No recipient block for an invoice without customer (change invoices-without-customer, design D3).
		Invoice.CustomerCopy c = invoice.customer();
		if (c != null) {
			t.normal("Kunde Nr. " + c.number());
			t.normal(c.name());
			if (c.street() != null) {
				t.normal(c.street());
			}
			if (c.postalCode() != null || c.city() != null) {
				t.normal(((c.postalCode() == null ? "" : c.postalCode()) + " " + (c.city() == null ? "" : c.city()))
					.trim());
			}
		}
		t.separator();
		for (Invoice.Line l : invoice.lines()) {
			t.normal(columns(l.qty() + " x " + l.name(), Money.format(l.amountRappen()), width));
			if (l.qty() > 1) {
				t.normal("    à " + Money.format(l.unitPriceRappen()));
			}
			if (l.note() != null) {
				t.normal("    > " + l.note());
			}
		}
		t.separator();
		t.large(columns("Total CHF", Money.format(invoice.totalRappen()), width / 2));
		if (invoice.vatEnabled()) {
			t.normal("");
			t.normal("MWST-Nr. " + invoice.vatUid());
			t.normal(table("Satz", "Netto", "MWST", "Brutto", width));
			for (Vat.Row v : invoice.vat()) {
				t.normal(table(VatRates.format(v.ratePermille()) + "%", Money.format(v.netRappen()),
						Money.format(v.vatRappen()), Money.format(v.grossRappen()), width));
			}
		}
		if (invoice.status() == Invoice.Status.CANCELLED) {
			t.separator();
			t.normal("Storniert am " + DATE.format(invoice.cancelledAt().atZone(zone)));
			t.normal("Grund: " + invoice.cancelReason());
		}
		if (b.iban() != null) {
			t.separator();
			t.normal("IBAN " + groups(b.iban()));
			if (b.accountHolder() != null) {
				t.normal(b.accountHolder());
			}
		}
		t.normal("");
		t.normal("Vielen Dank!");
		return t.build();
	}

	/** {@code left} and {@code right} on one line, {@code left} shortened if needed. */
	static String columns(String left, String right) {
		return columns(left, right, WIDTH);
	}

	static String columns(String left, String right, int width) {
		int room = width - right.length() - 1;
		String l = left.length() > room ? left.substring(0, Math.max(0, room - 1)) + "." : left;
		return l + " ".repeat(width - l.length() - right.length()) + right;
	}

	/** Rate, net, VAT, and gross in columns of 9/13/13/13 characters (80 mm) or 5/9/9/9 (58 mm). */
	private static String table(String rate, String net, String vat, String gross, int width) {
		int first = width >= 48 ? 9 : 5;
		int other = (width - first) / 3;
		return pad(rate, first, false) + pad(net, other, true) + pad(vat, other, true) + pad(gross, other, true);
	}

	/** Splits {@code text} into rows of at most {@code width} characters, at spaces where possible. */
	static java.util.List<String> wrap(String text, int width) {
		java.util.List<String> rows = new java.util.ArrayList<>();
		String rest = text;
		while (rest.length() > width) {
			int cut = rest.lastIndexOf(' ', width);
			if (cut <= 0) {
				rows.add(rest.substring(0, width));
				rest = rest.substring(width);
			}
			else {
				rows.add(rest.substring(0, cut));
				rest = rest.substring(cut + 1);
			}
		}
		rows.add(rest);
		return rows;
	}

	/** Adds text rows wrapped to the paper: normal rows to its columns, large rows to half of them. */
	private record Rows(Ticket.Builder t) {

		void normal(String text) {
			wrap(text, t.columns()).forEach(t::normal);
		}

		void large(String text) {
			wrap(text, t.columns() / 2).forEach(t::large);
		}

		void image(String ref) {
			t.image(ref);
		}

		void separator() {
			t.separator();
		}

		Ticket build() {
			return t.build();
		}

	}

	private static String pad(String s, int width, boolean right) {
		String p = " ".repeat(Math.max(0, width - s.length()));
		return right ? p + s : s + p;
	}

	private static String groups(String iban) {
		return iban.replaceAll("(.{4})(?!$)", "$1 ");
	}

}
