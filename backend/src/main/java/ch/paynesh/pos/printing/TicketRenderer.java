package ch.paynesh.pos.printing;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.List;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import ch.paynesh.pos.order.Order;
import ch.paynesh.pos.order.OrderLine;

/**
 * Production ticket layout (spec ticket-printing, "Ticket content" and "Cancellation tickets"). Callers pass the
 * lines routed to one printer. Prices are left out on purpose.
 */
@Component
public class TicketRenderer {

	private static final DateTimeFormatter TIME = DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm");

	private final Clock clock;

	private final ZoneId zone;

	public TicketRenderer(Clock clock, @Value("${pos.time-zone}") ZoneId zone) {
		this.clock = clock;
		this.zone = zone;
	}

	/**
	 * The ticket for the lines of a sent order that go to one printer. {@code logoRef} is the logo to print first, or
	 * null; once numbered, it sits directly below the ticket number (change add-business-logo, design D6). Separators
	 * fit the printer's {@code paper} (change add-escpos-printers, design D2).
	 */
	public Ticket order(Order order, List<OrderLine> lines, String logoRef, Printer.PaperWidth paper) {
		var t = logo(Ticket.builder(paper), logoRef)
			.large("Table " + order.tableLabel())
			.large("Order " + order.id())
			.large(order.sentByName())
			.large(format(order.sentAt()))
			.separator();
		lines(t, lines);
		return t.build();
	}

	/**
	 * A cancellation ticket for one printer: a single cancelled line, or all of the printer's lines that a void
	 * cancelled. {@code logoRef} as for {@link #order}.
	 */
	public Ticket storno(Order order, List<OrderLine> lines, String reason, boolean orderVoided, String logoRef,
			Printer.PaperWidth paper) {
		var t = logo(Ticket.builder(paper), logoRef)
			.large("*** STORNO ***")
			.large("Table " + order.tableLabel())
			.large("Order " + order.id() + (orderVoided ? " voided" : ""))
			.large(format(clock.instant()))
			.separator();
		lines(t, lines);
		return t.separator().large("Reason: " + reason).build();
	}

	/**
	 * Says what the printer prints: the categories of its tickets and/or receipts (design D8). {@code logoRef} is
	 * printed first so admins can check the logo quality, or null.
	 */
	public Ticket testTicket(Printer printer, List<PrinterRepository.CategoryRef> categories, String logoRef) {
		var t = logo(Ticket.builder(printer.paperWidth()), logoRef).large("Test print").large(printer.name()).large(format(clock.instant())).separator();
		if (printer.printsTickets()) {
			t.normal("Prints tickets: " + (categories.isEmpty() ? "no categories"
					: String.join(", ", categories.stream().map(PrinterRepository.CategoryRef::name).toList())));
		}
		if (printer.printsReceipts()) {
			t.normal("Prints receipts");
		}
		if (!printer.printsTickets() && !printer.printsReceipts()) {
			t.normal("Prints nothing (tickets and receipts are off)");
		}
		return t.normal("Umlauts: ä ö ü Ä Ö Ü é è à ç").build();
	}

	private static Ticket.Builder logo(Ticket.Builder t, String logoRef) {
		return logoRef == null ? t : t.image(logoRef);
	}

	private static void lines(Ticket.Builder t, List<OrderLine> lines) {
		for (OrderLine line : lines) {
			t.large(line.qty() + " x " + line.name());
			if (line.note() != null) {
				t.large("  > " + line.note());
			}
		}
	}

	private String format(Instant instant) {
		return TIME.format(instant.atZone(zone));
	}

}
