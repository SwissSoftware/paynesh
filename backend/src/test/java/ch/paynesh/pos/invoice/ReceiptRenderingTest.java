package ch.paynesh.pos.invoice;

import static org.assertj.core.api.Assertions.assertThat;

import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;

import org.junit.jupiter.api.Test;

import ch.paynesh.pos.printing.Printer;
import ch.paynesh.pos.printing.Ticket;

class ReceiptRenderingTest {

	private final ReceiptRenderer renderer = new ReceiptRenderer(ZoneId.of("Europe/Zurich"));

	private static final Invoice.Business BUSINESS = new Invoice.Business("Kosmetik Aurora", "Bahnhofstrasse 1",
			"3000", "Bern", "031 123 45 67", null, null, "CH9300762011623852957", "Aurora GmbH", null, false);

	private static final Invoice.CustomerCopy LAURA = new Invoice.CustomerCopy(42, "Laura Meier", "Bahnhofstrasse 5",
			"3000", "Bern");

	@Test
	void receiptWithoutVat() {
		assertThat(renderer.render(invoice(false, Invoice.Status.OPEN), false).encode()).isEqualTo("""
				# Kosmetik Aurora
				  Bahnhofstrasse 1
				  3000 Bern
				  Tel. 031 123 45 67
				  ------------------------------------------------
				# Rechnung 2026-0042
				  Datum 13.11.2026
				  Kunde Nr. 42
				  Laura Meier
				  Bahnhofstrasse 5
				  3000 Bern
				  ------------------------------------------------
				  1 x Facial                                120.00
				      > sensitive skin
				  2 x Eyebrow tint                           50.00
				      à 25.00
				  ------------------------------------------------
				# Total CHF         170.00
				  ------------------------------------------------
				  IBAN CH93 0076 2011 6238 5295 7
				  Aurora GmbH
				 \s
				  Vielen Dank!""");
	}

	/** Change invoices-without-customer, design D3: no recipient block, everything else unchanged. */
	@Test
	void receiptWithoutCustomerHasNoRecipient() {
		Invoice withCustomer = invoice(false, Invoice.Status.OPEN);
		Invoice without = new Invoice(withCustomer.id(), withCustomer.number(), withCustomer.orderId(), null,
				withCustomer.invoiceDate(), withCustomer.issuedAt(), withCustomer.issuedByName(), withCustomer.business(),
				null, false, null, withCustomer.totalRappen(), withCustomer.status(), null, null, null,
				withCustomer.lines(), withCustomer.vat(), withCustomer.payments());
		String text = renderer.render(without, false).encode();
		assertThat(text).contains("# Kosmetik Aurora", "# Rechnung 2026-0042", "Datum 13.11.2026", "1 x Facial",
				"# Total CHF         170.00")
			.doesNotContain("Kunde Nr.", "Laura Meier", "Bahnhofstrasse 5");
		assertThat(text.lines().count()).isEqualTo(renderer.render(withCustomer, false).encode().lines().count() - 4);
	}

	@Test
	void receiptWithVatShowsUidAndRates() {
		String text = renderer.render(invoice(true, Invoice.Status.OPEN), false).encode();
		assertThat(text).contains("""
				# Total CHF         170.00
				 \s
				  MWST-Nr. CHE-116.281.710 MWST
				  Satz             Netto         MWST       Brutto
				  8.1%            157.26        12.74       170.00
				""");
	}

	@Test
	void copyIsMarkedKopie() {
		String text = renderer.render(invoice(false, Invoice.Status.PAID), true).encode();
		assertThat(text).startsWith("# *** KOPIE ***\n# Kosmetik Aurora\n");
	}

	@Test
	void cancelledReceiptIsMarkedStorniertWithTheReason() {
		String text = renderer.render(invoice(false, Invoice.Status.CANCELLED), true).encode();
		assertThat(text).startsWith("# *** KOPIE ***\n# *** STORNIERT ***\n# Kosmetik Aurora\n");
		assertThat(text).contains("  Storniert am 14.11.2026\n  Grund: wrong service\n");
	}

	// --- logo (change add-business-logo)

	private static final String LOGO = "0123456789abcdef0123456789abcdef.png";

	@Test
	void logoOnReceiptsPrintsTheLogoFirstAfterTheBanners() {
		Invoice invoice = withBusiness(invoice(false, Invoice.Status.CANCELLED), LOGO, true);
		assertThat(renderer.render(invoice, false).encode()).startsWith("# *** STORNIERT ***\n@ " + LOGO
				+ "\n# Kosmetik Aurora\n");
		assertThat(renderer.render(invoice, true).encode())
			.startsWith("# *** KOPIE ***\n# *** STORNIERT ***\n@ " + LOGO + "\n# Kosmetik Aurora\n");
		assertThat(renderer.render(withBusiness(invoice(false, Invoice.Status.OPEN), LOGO, true), false).encode())
			.startsWith("@ " + LOGO + "\n# Kosmetik Aurora\n");
	}

	@Test
	void logoIsNotPrintedWhileLogoOnReceiptsIsOff() {
		String text = renderer.render(withBusiness(invoice(false, Invoice.Status.OPEN), LOGO, false), false).encode();
		assertThat(text).startsWith("# Kosmetik Aurora\n").doesNotContain("@ ");
	}

	@Test
	void logoOnReceiptsWithoutLogoPrintsNoLogo() {
		String text = renderer.render(withBusiness(invoice(false, Invoice.Status.OPEN), null, true), false).encode();
		assertThat(text).isEqualTo(renderer.render(invoice(false, Invoice.Status.OPEN), false).encode());
	}

	private static Invoice withBusiness(Invoice i, String logoRef, boolean logoOnReceipts) {
		var b = i.business();
		var business = new Invoice.Business(b.name(), b.street(), b.postalCode(), b.city(), b.phone(), b.email(),
				b.website(), b.iban(), b.accountHolder(), logoRef, logoOnReceipts);
		return new Invoice(i.id(), i.number(), i.orderId(), i.customerId(), i.invoiceDate(), i.issuedAt(),
				i.issuedByName(), business, i.customer(), i.vatEnabled(), i.vatUid(), i.totalRappen(), i.status(),
				i.cancelledAt(), i.cancelledByName(), i.cancelReason(), i.lines(), i.vat(), i.payments());
	}

	@Test
	void longNamesAreShortenedToKeepTheAmount() {
		assertThat(ReceiptRenderer.columns("1 x " + "Very long treatment name ".repeat(3), "120.00"))
			.hasSize(48)
			.endsWith(". 120.00");
	}

	/** Change add-escpos-printers, spec ticket-printing "ESC/POS ticket content", scenario "58 mm paper". */
	@Test
	void receiptOn58mmPaperKeepsRowsWithin32CharactersAndPricesRightAligned() {
		Invoice invoice = withLongAddress(invoice(true, Invoice.Status.OPEN));
		List<Ticket.Row> rows = renderer.render(invoice, false, Printer.PaperWidth.MM58).rows();

		for (Ticket.Row row : rows) {
			assertThat(row.text().length()).as(row.text()).isLessThanOrEqualTo(row.large() ? 16 : 32);
		}
		String text = renderer.render(invoice, false, Printer.PaperWidth.MM58).encode();
		assertThat(text).contains("""
				  --------------------------------
				  1 x Facial                120.00
				      > sensitive skin
				  2 x Eyebrow tint           50.00
				      à 25.00
				  --------------------------------
				# Total CHF 170.00
				""");
		assertThat(text).contains("  Satz     Netto     MWST   Brutto\n  8.1%    157.26    12.74   170.00");
		assertThat(text).contains("  Kosmetik Aurora Beauty and\n  Wellness Lounge Bern\n");
	}

	@Test
	void receiptOn80mmPaperIsUnchanged() {
		Invoice invoice = invoice(true, Invoice.Status.OPEN);
		assertThat(renderer.render(invoice, false, Printer.PaperWidth.MM80).encode())
			.isEqualTo(renderer.render(invoice, false).encode());
	}

	private static Invoice withLongAddress(Invoice i) {
		Invoice.Business b = i.business();
		var business = new Invoice.Business(b.name(), b.street(), b.postalCode(), b.city(), b.phone(),
				"Kosmetik Aurora Beauty and Wellness Lounge Bern", b.website(), b.iban(), b.accountHolder(), b.logoRef(),
				b.receiptLogo());
		return new Invoice(i.id(), i.number(), i.orderId(), i.customerId(), i.invoiceDate(), i.issuedAt(),
				i.issuedByName(), business, i.customer(), i.vatEnabled(), i.vatUid(), i.totalRappen(), i.status(),
				i.cancelledAt(), i.cancelledByName(), i.cancelReason(), i.lines(), i.vat(), i.payments());
	}

	private static Invoice invoice(boolean vat, Invoice.Status status) {
		var lines = List.of(new Invoice.Line(1, "Facial", "Face", 1, 12000, 81, 12000, "sensitive skin"),
				new Invoice.Line(2, "Eyebrow tint", "Face", 2, 2500, 81, 5000, null));
		var vatRows = vat ? List.of(new Vat.Row(81, 17000, 15726, 1274)) : List.<Vat.Row>of();
		boolean cancelled = status == Invoice.Status.CANCELLED;
		return new Invoice(1, "2026-0042", 7, 3L, LocalDate.of(2026, 11, 13), Instant.parse("2026-11-13T10:00:00Z"),
				"Anna", BUSINESS, LAURA, vat, vat ? "CHE-116.281.710 MWST" : null, 17000, status,
				cancelled ? Instant.parse("2026-11-13T23:30:00Z") : null, cancelled ? "Boss" : null,
				cancelled ? "wrong service" : null, lines, vatRows, List.of());
	}

}
