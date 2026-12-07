package ch.paynesh.pos.printing;

import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.fasterxml.jackson.annotation.JsonCreator;
import com.fasterxml.jackson.annotation.JsonValue;

import ch.paynesh.pos.common.ApiException;
import ch.paynesh.pos.settings.Settings;
import ch.paynesh.pos.settings.SettingsService;

/** Printer configuration (spec ticket-printing, "Printer configuration"). */
@Service
public class PrinterService {

	private final PrinterRepository printers;

	private final PrinterTransports transports;

	private final TicketRenderer renderer;

	private final PrintJobRepository jobs;

	private final SettingsService settings;

	private final EscPosEncoder escpos;

	private final BridgeTestPrints bridgeTests;

	public PrinterService(PrinterRepository printers, PrinterTransports transports, TicketRenderer renderer,
			PrintJobRepository jobs, SettingsService settings, EscPosEncoder escpos, BridgeTestPrints bridgeTests) {
		this.escpos = escpos;
		this.bridgeTests = bridgeTests;
		this.printers = printers;
		this.transports = transports;
		this.renderer = renderer;
		this.jobs = jobs;
		this.settings = settings;
	}

	/**
	 * A printer as an admin configures it. {@code connection}, {@code port}, and {@code paperWidth} may be null: new
	 * printers then are Epson ePOS-Print printers on 80 mm paper (ESC/POS on port 9100), and an edit keeps the saved
	 * values, so apps that do not know them yet do not change them (change add-escpos-printers, migration plan).
	 */
	public record PrinterInput(String name, String address, String deviceId, boolean printsTickets,
			boolean printsReceipts, List<Long> categoryIds, boolean active, Printer.Connection connection, Integer port,
			Printer.PaperWidth paperWidth, Printer.UsbIdentity usb) {

		public PrinterInput {
			categoryIds = categoryIds == null ? List.of() : List.copyOf(categoryIds);
		}

		public PrinterInput(String name, String address, String deviceId, boolean printsTickets,
				boolean printsReceipts, List<Long> categoryIds, boolean active) {
			this(name, address, deviceId, printsTickets, printsReceipts, categoryIds, active, null, null, null, null);
		}

	}

	/**
	 * What happens to the open tickets of a printer that is deactivated or deleted (change redirect-open-tickets,
	 * design D2): redirect them to {@code target}, or discard them.
	 */
	public record OpenTicketsChoice(Action action, Long target) {

		public enum Action {

			REDIRECT, DISCARD;

			@JsonValue
			public String value() {
				return name().toLowerCase(Locale.ROOT);
			}

			/** "redirect" or "discard"; anything else is a validation error on {@code openTickets}. */
			@JsonCreator
			public static Action parse(String value) {
				for (Action a : values()) {
					if (a.value().equals(value)) {
						return a;
					}
				}
				throw ApiException.validation(OPEN_TICKETS, "Choose redirect or discard");
			}

		}

	}

	/**
	 * A saved printer, with the print bridge token when this save paired it with the calling device (change
	 * add-escpos-printers, design D4): only then is the token ever shown.
	 */
	public record Saved(Printer printer, String bridgeToken) {
	}

	/** The printer a 409 "open-tickets" suggests as target. */
	public record TargetRef(long id, String name) {
	}

	static final String OPEN_TICKETS = "openTickets";

	static final String TARGET = "target";

	public List<Printer> list() {
		return printers.findAll();
	}

	@Transactional
	public Saved create(PrinterInput in) {
		check(in, -1);
		try {
			PrinterRepository.Fields fields = fields(in, null);
			long id = printers.insert(fields);
			printers.setCategories(id, in.categoryIds());
			String token = fields.connection() == Printer.Connection.USB ? newToken(id, null) : null;
			return new Saved(get(id), token);
		}
		catch (DuplicateKeyException ex) {
			throw conflictOnSave(in, -1);
		}
	}

	/**
	 * Saves the printer. Deactivating it with open tickets needs {@code choice} (change redirect-open-tickets, design
	 * D2); otherwise {@code choice} is ignored.
	 */
	@Transactional
	public Saved update(long id, PrinterInput in, OpenTicketsChoice choice) {
		Printer existing = lock(id);
		check(in, id);
		if (existing.active() && !in.active()) {
			handleOpenTickets(existing, choice, false);
		}
		PrinterRepository.Fields fields = fields(in, existing);
		try {
			printers.update(id, fields);
			printers.setCategories(id, in.categoryIds());
		}
		catch (DuplicateKeyException ex) {
			throw conflictOnSave(in, id);
		}
		// A printer that becomes a USB printer is paired with the device saving it.
		String token = fields.connection() == Printer.Connection.USB && existing.connection() != Printer.Connection.USB
				? newToken(id, null) : null;
		return new Saved(get(id), token);
	}

	/**
	 * Pairs the USB printer with the calling device (design D4): a new token, returned once; the previous device's
	 * token stops working. {@code usb} updates the printer's USB identity when the new device sees another one.
	 */
	@Transactional
	public Saved pair(long id, Printer.UsbIdentity usb) {
		Printer printer = lock(id);
		if (printer.connection() != Printer.Connection.USB) {
			throw ApiException.conflict("Only USB printers are paired with a device");
		}
		String token = newToken(id, usb == null ? null
				: new Printer.UsbIdentity(usb.vendorId(), usb.productId(),
						usb.serial() == null || usb.serial().isBlank() ? null : usb.serial().trim()));
		return new Saved(get(id), token);
	}

	private String newToken(long id, Printer.UsbIdentity usb) {
		String token = BridgeTokens.generate();
		printers.pair(id, BridgeTokens.hash(token), usb);
		return token;
	}

	/**
	 * Prints a test ticket right away, without the job queue, so the admin sees the result. Nothing is retried. It
	 * shows the logo while a logo is set and either logo switch is on (change add-business-logo).
	 */
	public PrintResult testPrint(long id) {
		Printer printer = get(id);
		Settings s = settings.get();
		Ticket ticket = renderer.testTicket(printer, printers.categories(id), s.testPrintLogo() ? s.logoRef() : null);
		if (printer.connection() == Printer.Connection.USB) {
			// Printed by the printer's print bridge (change add-escpos-printers, design D8).
			return bridgeTests.print(id, escpos.encode(ticket, printer.paperWidth()));
		}
		return transports.of(printer).print(printer, ticket);
	}

	public List<PrinterRepository.CategoryRef> categories(long printerId) {
		return printers.categories(printerId);
	}

	public List<PrinterRepository.CategoryRef> unprintedCategories() {
		return printers.unprintedCategories();
	}

	public List<PrinterRepository.StationSeen> stationsShowing(long printerId) {
		return printers.stationsShowing(printerId);
	}

	/**
	 * Deletes the printer, also when it printed before (change delete-printers): its tickets keep its name. With open
	 * tickets it needs {@code choice}, so no ticket is left that would never be printed or resolved (change
	 * redirect-open-tickets, design D2).
	 */
	@Transactional
	public void delete(long id, OpenTicketsChoice choice) {
		Printer printer = lock(id);
		handleOpenTickets(printer, choice, true);
		printers.delete(id);
	}

	/**
	 * Redirects or discards the printer's open tickets as chosen, in the caller's transaction, with the printer row
	 * locked (design D2, D4 to D6). Without open tickets nothing happens. Without a choice, or with an invalid one,
	 * nothing changes and the request is rejected with 409.
	 */
	private void handleOpenTickets(Printer printer, OpenTicketsChoice choice, boolean deleting) {
		PrintJobRepository.OpenTickets open = jobs.countOpen(printer.id());
		if (!open.any()) {
			return;
		}
		if (choice == null || choice.action() == null) {
			int pending = open.pending() + open.printing();
			int total = pending + open.unclear();
			String message = "The printer has " + total + " open ticket" + (total == 1 ? "" : "s")
					+ (open.unclear() > 0 ? " (" + open.unclear() + " unclear)" : "")
					+ ": redirect them to another printer or discard them";
			throw ApiException.conflict(message)
				.with("code", "open-tickets")
				.with("pending", pending)
				.with("unclear", open.unclear())
				.with("suggestedTarget",
						printers.suggestedTarget(printer).map(p -> new TargetRef(p.id(), p.name())).orElse(null));
		}
		if (open.printing() > 0) {
			throw ApiException.conflict("A ticket is being printed right now; try again in a few seconds");
		}
		if (choice.action() == OpenTicketsChoice.Action.DISCARD) {
			if (deleting && open.unclear() > 0) {
				throw invalid(OPEN_TICKETS, open.unclear() == 1
						? "The unclear ticket needs a target printer or a resolution at the station"
						: "The " + open.unclear() + " unclear tickets need a target printer or a resolution at the station");
			}
			jobs.failAllPending(printer.id(), deleting ? PrintJobs.PRINTER_DELETED : PrintJobs.NO_ACTIVE_PRINTER);
			return;
		}
		redirect(printer, target(printer, choice.target()));
	}

	/** The target of a redirect: another printer that exists and is active, locked until the transaction ends. */
	private Printer target(Printer printer, Long targetId) {
		if (targetId == null) {
			throw invalid(TARGET, "Choose the printer to redirect the open tickets to");
		}
		if (targetId == printer.id()) {
			throw invalid(TARGET, "Choose another printer as target");
		}
		Printer target = printers.findByIdForUpdate(targetId)
			.orElseThrow(() -> invalid(TARGET, "The target printer does not exist any more"));
		if (!target.active()) {
			throw invalid(TARGET, "The target printer \"" + target.name() + "\" is not active");
		}
		return target;
	}

	/**
	 * Pending tickets move in their order and get the target's name and next number; reprints keep theirs. Unresolved
	 * unclear tickets move unchanged and are not sent. Lines of the moved tickets' orders count as routed to the target
	 * (design D4, D5).
	 */
	private void redirect(Printer from, Printer to) {
		Set<Long> orders = new LinkedHashSet<>();
		for (PrintJob job : jobs.findPendingForUpdate(from.id())) {
			String content = job.content();
			Integer no = job.ticketNo();
			if (job.reprintOf() == null) {
				no = printers.nextTicketNo(to.id());
				content = Ticket.decode(content).relabeled(to.name(), no).encode();
			}
			if (jobs.redirectPending(job.id(), from.id(), to.id(), content, no) && job.orderId() != null) {
				orders.add(job.orderId());
			}
		}
		for (PrintJob job : jobs.findUnresolvedForUpdate(from.id())) {
			if (jobs.moveUnclear(job.id(), from.id(), to.id()) && job.orderId() != null) {
				orders.add(job.orderId());
			}
		}
		printers.moveLineRouting(orders, from.id(), to.id());
	}

	private static ApiException invalid(String field, String message) {
		return new ApiException(HttpStatus.CONFLICT, message, Map.of(field, message));
	}

	private Printer lock(long id) {
		return printers.findByIdForUpdate(id).orElseThrow(() -> ApiException.notFound("Printer"));
	}

	public Printer get(long id) {
		return printers.findById(id).orElseThrow(() -> ApiException.notFound("Printer"));
	}

	/**
	 * Names are unique and assigned categories must exist. Any number of printers may print a category or receipts,
	 * in every venue mode (change printer-category-routing, spec ticket-printing "Printer configuration").
	 */
	private void check(PrinterInput in, long id) {
		if (printers.existsByName(in.name().trim(), id)) {
			throw ApiException.validation("name", "A printer with this name already exists");
		}
		List<Long> missing = printers.missingCategories(in.categoryIds());
		if (!missing.isEmpty()) {
			throw ApiException.validation("categoryIds", "Unknown category: " + missing.get(0));
		}
	}

	/** Lost a race with another admin; report it the same way as the checks above. */
	private ApiException conflictOnSave(PrinterInput in, long id) {
		check(in, id);
		return ApiException.conflict("The printer configuration was changed meanwhile. Please try again.");
	}

	private static String deviceId(PrinterInput in) {
		return in.deviceId() == null || in.deviceId().isBlank() ? "local_printer" : in.deviceId().trim();
	}

	/**
	 * The values to save (design D1). Missing values come from {@code existing}, or are the defaults for a new
	 * printer. Epson and ESC/POS printers need an address; a USB printer has none and needs the USB identity of the
	 * device's printer.
	 */
	private static PrinterRepository.Fields fields(PrinterInput in, Printer existing) {
		Printer.Connection connection = in.connection() != null ? in.connection()
				: existing != null ? existing.connection() : Printer.Connection.EPOS;
		Printer.PaperWidth paper = in.paperWidth() != null ? in.paperWidth()
				: existing != null ? existing.paperWidth() : Printer.PaperWidth.MM80;
		String address = in.address() == null || in.address().isBlank() ? null : in.address().trim();
		Integer port = null;
		Printer.UsbIdentity usb = null;
		switch (connection) {
			case EPOS -> requireAddress(address);
			case ESCPOS -> {
				requireAddress(address);
				port = in.port() != null ? in.port()
						: existing != null && existing.connection() == Printer.Connection.ESCPOS ? existing.port() : null;
				if (port == null) {
					port = Printer.DEFAULT_ESCPOS_PORT;
				}
				if (port < 1 || port > 65535) {
					throw ApiException.validation("port", "Enter a port from 1 to 65535");
				}
			}
			case USB -> {
				address = null;
				usb = in.usb() != null ? in.usb()
						: existing != null && existing.connection() == Printer.Connection.USB ? existing.usb() : null;
				if (usb == null) {
					throw ApiException.validation("usb", "Add a USB printer on the device it is connected to");
				}
				usb = new Printer.UsbIdentity(usb.vendorId(), usb.productId(),
						usb.serial() == null || usb.serial().isBlank() ? null : usb.serial().trim());
			}
		}
		return new PrinterRepository.Fields(in.name().trim(), address, deviceId(in), in.printsTickets(),
				in.printsReceipts(), in.active(), connection, port, paper, usb);
	}

	private static void requireAddress(String address) {
		if (address == null) {
			throw ApiException.validation("address", "Enter the printer's IP address or host name");
		}
	}

}
