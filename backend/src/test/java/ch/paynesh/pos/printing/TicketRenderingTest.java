package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.util.List;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;


/** Snapshots of the tickets an order produces (spec ticket-printing, "Route lines by category" and "Ticket content"). */
class TicketRenderingTest extends PrintingTestSupport {

	private static final String LINE = "  " + "-".repeat(48);

	private String waiter;

	private String admin;

	private long cola;

	private long beer;

	private long pizza;

	@BeforeEach
	void setUp() throws Exception {
		waiter = waiterToken();
		admin = adminToken();
		printer("Bar", OFFLINE, Station.BAR);
		printer("Kitchen", OFFLINE, Station.KITCHEN);
		cola = item("Drinks", "Cola", Station.BAR);
		beer = item("Drinks", "Beer", Station.BAR);
		pizza = item("Pizzas", "Margherita", Station.KITCHEN);
		clock.set("2026-10-29T18:30:00Z");
	}

	@Test
	void mixedOrderGivesOneTicketPerPrinterWithOnlyItsLines() throws Exception {
		long id = sendOrder(waiter, "12", line(cola, 2), line(pizza, 1, "extra spicy"), line(beer, 1));

		assertThat(jobs(id)).hasSize(2);
		assertThat(job(id, Station.BAR).content()).isEqualTo("""
				# BAR 0001
				# Table 12
				# Order %d
				# anna Display
				# 29.10.2026 19:30
				%s
				# 2 x Cola
				# 1 x Beer""".formatted(id, LINE));
		assertThat(job(id, Station.KITCHEN).content()).isEqualTo("""
				# KITCHEN 0001
				# Table 12
				# Order %d
				# anna Display
				# 29.10.2026 19:30
				%s
				# 1 x Margherita
				#   > extra spicy""".formatted(id, LINE));
		assertThat(job(id, Station.BAR).printerName()).isEqualTo("Bar");
		assertThat(job(id, Station.KITCHEN).printerName()).isEqualTo("Kitchen");
		assertThat(jobs(id)).allSatisfy(j -> {
			assertThat(j.kind()).isEqualTo(PrintJob.Kind.NORMAL);
			assertThat(j.status()).isEqualTo(PrintJob.Status.PENDING);
		});
	}

	@Test
	void drinksOnlyGoToTheBarOnly() throws Exception {
		long id = sendOrder(waiter, "3", line(cola, 1));

		assertThat(jobs(id)).singleElement().satisfies(j -> assertThat(j.printerName()).isEqualTo("Bar"));
	}

	@Test
	void cancelledLinePrintsAStornoOnItsPrinter() throws Exception {
		long id = sendOrder(waiter, "12", line(cola, 2), line(pizza, 1));
		clock.set("2026-10-29T18:45:00Z");

		postJson(admin, "/admin/orders/" + id + "/lines/" + lineId(id, "Cola") + "/cancel", json("reason", "spilled"))
			.andExpect(status().isOk());

		PrintJob storno = jobs(id).getLast();
		assertThat(storno.kind()).isEqualTo(PrintJob.Kind.STORNO);
		assertThat(storno.printerName()).isEqualTo("Bar");
		assertThat(storno.ticketNo()).isEqualTo(2);
		assertThat(storno.content()).isEqualTo("""
				# BAR 0002
				# *** STORNO ***
				# Table 12
				# Order %d
				# 29.10.2026 19:45
				%s
				# 2 x Cola
				%s
				# Reason: spilled""".formatted(id, LINE, LINE));
	}

	@Test
	void voidPrintsAtMostOneStornoPerPrinterWithTheLinesStillSent() throws Exception {
		long id = sendOrder(waiter, "12", line(cola, 2), line(beer, 1), line(pizza, 1));
		postJson(admin, "/admin/orders/" + id + "/lines/" + lineId(id, "Beer") + "/cancel", json("reason", "wrong"))
			.andExpect(status().isOk());
		clock.set("2026-10-29T19:00:00Z");

		postJson(admin, "/admin/orders/" + id + "/void", json("reason", "guests left")).andExpect(status().isOk());

		var voidTickets = jobs(id).stream().filter(j -> j.kind() == PrintJob.Kind.STORNO).skip(1).toList();
		assertThat(voidTickets).hasSize(2);
		assertThat(voidTickets.get(0).content()).isEqualTo("""
				# BAR 0003
				# *** STORNO ***
				# Table 12
				# Order %d voided
				# 29.10.2026 20:00
				%s
				# 2 x Cola
				%s
				# Reason: guests left""".formatted(id, LINE, LINE));
		assertThat(voidTickets.get(1).printerName()).isEqualTo("Kitchen");
		assertThat(voidTickets.get(1).content()).startsWith("# KITCHEN 0002\n")
			.contains("# 1 x Margherita")
			.doesNotContain("Cola");
	}

	@Test
	void reprintIsTheSameTicketMarkedReprint() throws Exception {
		long id = sendOrder(waiter, "12", line(pizza, 1));
		PrintJob original = job(id, Station.KITCHEN);
		jobRepository.markFailed(original.id(), "paper end");

		postJson(waiter, "/orders/" + id + "/tickets/" + original.id() + "/reprint", "").andExpect(status().isCreated());

		PrintJob reprint = jobs(id).getLast();
		assertThat(reprint.kind()).isEqualTo(PrintJob.Kind.REPRINT);
		assertThat(reprint.reprintOf()).isEqualTo(original.id());
		assertThat(reprint.content()).isEqualTo("# *** REPRINT ***\n" + original.content());
		assertThat(original.content()).startsWith("# KITCHEN 0001\n");
		assertThat(reprint.ticketNo()).isEqualTo(original.ticketNo()).isEqualTo(1);
	}

	@Test
	void ticketsRoundTripThroughStorage() {
		var ticket = new Ticket(java.util.List.of(new Ticket.Row(true, "Table 1"), new Ticket.Row(false, ""),
				new Ticket.Row(false, "a # b")));
		assertThat(Ticket.decode(ticket.encode())).isEqualTo(ticket);
	}

	@Test
	void testTicketSaysWhatThePrinterPrints() {
		var both = new Printer(1, "Counter", OFFLINE, "local_printer", true, true, true);
		var none = new Printer(2, "Spare", OFFLINE, "local_printer", false, false, true);

		assertThat(renderer.testTicket(both, List.of(new PrinterRepository.CategoryRef(1, "Beer"),
				new PrinterRepository.CategoryRef(2, "Soft drinks")), null)
			.encode()).contains("Prints tickets: Beer, Soft drinks").contains("Prints receipts");
		assertThat(renderer.testTicket(none, List.of(), null).encode())
			.contains("Prints nothing (tickets and receipts are off)");
	}

	// --- logo (change add-business-logo, design D6)

	/** Sets a logo and the two switches; returns the logo reference. */
	private String logo(boolean onTickets, boolean onReceipts) {
		String ref = settingsService.replaceLogo(ch.paynesh.pos.support.TestImages.png(300, 100)).logoRef();
		jdbc.sql("UPDATE installation_settings SET logo_on_tickets = ?, logo_on_receipts = ?")
			.params(onTickets, onReceipts)
			.update();
		return ref;
	}

	@Test
	void logoOnTicketsPrintsTheLogoDirectlyBelowTheTicketNumber() throws Exception {
		String ref = logo(true, false);
		long id = sendOrder(waiter, "12", line(pizza, 1));

		Ticket ticket = Ticket.decode(job(id, Station.KITCHEN).content());
		assertThat(ticket.rows().get(0).text()).isEqualTo("KITCHEN 0001");
		assertThat(ticket.rows().get(1)).isEqualTo(Ticket.Row.image(ref));
		assertThat(ticket.rows().get(2).text()).isEqualTo("Table 12");
		assertThat(ticket.rows()).filteredOn(Ticket.Row::isImage).hasSize(1);

		Ticket moved = ticket.relabeled("Bar", 9);
		assertThat(moved.rows().get(0).text()).isEqualTo("BAR 0009");
		assertThat(moved.rows().subList(1, moved.rows().size()))
			.isEqualTo(ticket.rows().subList(1, ticket.rows().size()));
	}

	@Test
	void stornoTicketPrintsTheLogoBelowItsNumber() throws Exception {
		String ref = logo(true, false);
		long id = sendOrder(waiter, "12", line(beer, 1));
		postJson(admin, "/admin/orders/" + id + "/lines/" + lineId(id, "Beer") + "/cancel", json("reason", "spilled"))
			.andExpect(status().isOk());

		PrintJob storno = jobs(id).getLast();
		assertThat(storno.kind()).isEqualTo(PrintJob.Kind.STORNO);
		assertThat(storno.content()).startsWith("# BAR 0002\n@ " + ref + "\n# *** STORNO ***\n");
	}

	@Test
	void noLogoWhileLogoOnTicketsIsOffEvenWithLogoOnReceipts() throws Exception {
		logo(false, true);
		long id = sendOrder(waiter, "12", line(pizza, 1), line(cola, 1));
		assertThat(jobs(id)).allSatisfy(j -> assertThat(j.content()).doesNotContain("\n@ "));

		logo(false, false);
		long second = sendOrder(waiter, "13", line(pizza, 1));
		assertThat(job(second, Station.KITCHEN).content()).doesNotContain("\n@ ");
	}

	@Test
	void logoOnTicketsWithoutLogoPrintsNoLogo() throws Exception {
		jdbc.sql("UPDATE installation_settings SET logo_on_tickets = TRUE").update();
		long id = sendOrder(waiter, "12", line(pizza, 1));
		assertThat(job(id, Station.KITCHEN).content()).doesNotContain("\n@ ");
	}

	@Test
	void testTicketShowsTheLogoWhileEitherSwitchIsOn() {
		var bar = new Printer(1, "Bar", OFFLINE, "local_printer", true, false, true);
		assertThat(renderer.testTicket(bar, List.of(), "0123456789abcdef0123456789abcdef.png").encode())
			.startsWith("@ 0123456789abcdef0123456789abcdef.png\n# Test print\n");
		assertThat(renderer.testTicket(bar, List.of(), null).encode()).startsWith("# Test print\n");
	}

	@Test
	void testPrintShowsTheLogoWhenALogoIsSetAndEitherSwitchIsOn() throws Exception {
		var fake = fakePrinter();
		long bar = printer("Test bar", fake.address(), Station.BAR);
		var testPrint = org.springframework.test.web.servlet.request.MockMvcRequestBuilders
			.post("/admin/printers/" + bar + "/test");

		logo(false, false);
		as(admin, testPrint).andExpect(status().isOk());
		logo(true, false);
		as(admin, testPrint).andExpect(status().isOk());
		logo(false, true);
		as(admin, testPrint).andExpect(status().isOk());

		assertThat(fake.printedTickets()).hasSize(3);
		assertThat(fake.printedTickets().get(0)).contains("Test print").doesNotContain("<image");
		assertThat(fake.printedTickets().get(1)).contains("<image ").contains("Test print");
		assertThat(fake.printedTickets().get(2)).contains("<image ").contains("Test print");
	}

	@org.springframework.beans.factory.annotation.Autowired
	TicketRenderer renderer;

	/** Change add-escpos-printers, design D2: separators fit the printer's paper; 80 mm stays as it was. */
	@Test
	void ticketOn58mmPaperHasShorterSeparators() throws Exception {
		long pass = printerRepository.insert(new PrinterRepository.Fields("Pass", "127.0.0.1", "local_printer", true,
				false, true, Printer.Connection.ESCPOS, 9100, Printer.PaperWidth.MM58, null));
		assign(pass, "Pizzas");
		long id = sendOrder(waiter, "12", line(pizza, 1));

		String content = jobs(id).stream().filter(j -> j.printerId() == pass).findFirst().orElseThrow().content();
		assertThat(content).contains("\n  " + "-".repeat(32) + "\n").doesNotContain("-".repeat(33));
		assertThat(job(id, Station.KITCHEN).content()).contains(LINE);
	}

}
