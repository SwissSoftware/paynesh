package ch.paynesh.pos.printing;

import java.time.Instant;
import java.util.List;

import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

import io.swagger.v3.oas.annotations.Operation;
import jakarta.servlet.http.HttpServletRequest;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

@RestController
@RequestMapping("/admin/printers")
@Tag(name = "Admin: printers")
public class PrinterAdminController {

	private final PrinterService service;

	private final PrinterStatusMonitor monitor;

	private final PrinterDiscovery discovery;

	private final DirectPrinting direct;

	private final LocalNetworks localNetworks;

	public PrinterAdminController(PrinterService service, PrinterStatusMonitor monitor, PrinterDiscovery discovery,
			DirectPrinting direct, LocalNetworks localNetworks) {
		this.service = service;
		this.monitor = monitor;
		this.discovery = discovery;
		this.direct = direct;
		this.localNetworks = localNetworks;
	}

	/**
	 * {@code printsTickets} means the printer prints the lines of {@code categories}, {@code printsReceipts} that it
	 * prints invoice receipts. {@code connection} is epos (Epson ePOS-Print at {@code address} with {@code deviceId}),
	 * escpos (ESC/POS at {@code address} and {@code port}), or usb (a USB printer {@code usb} on a device, printed
	 * through its print bridge; no address). {@code paperWidth} is 80 or 58 (mm). {@code status} is the printer's last
	 * known state, {@code statusDetail} an optional explanation (e.g. "print bridge not connected"), and
	 * {@code statusCheckedAt} when it was seen. {@code stations} are the active stations showing the printer, each
	 * with the time of its last poll.
	 */
	public record PrinterView(long id, String name, Printer.Connection connection, String address, Integer port,
			String deviceId, Printer.PaperWidth paperWidth, UsbView usb, boolean printsTickets, boolean printsReceipts,
			List<PrinterRepository.CategoryRef> categories, boolean active, PrinterState status, String statusDetail,
			Instant statusCheckedAt, List<PrinterRepository.StationSeen> stations, String bridgeToken) {

		PrinterView withToken(String token) {
			return new PrinterView(id, name, connection, address, port, deviceId, paperWidth, usb, printsTickets,
					printsReceipts, categories, active, status, statusDetail, statusCheckedAt, stations, token);
		}

	}

	/** A USB printer's identity: vendor and product id as numbers, serial or null. */
	public record UsbView(int vendorId, int productId, String serial) {

		static UsbView of(Printer.UsbIdentity usb) {
			return usb == null ? null : new UsbView(usb.vendorId(), usb.productId(), usb.serial());
		}

	}

	/**
	 * The printers, and the categories no active printer with tickets on prints (shown as information only).
	 * {@code directPrinting} is false on a hosted installation: it does not print, test, or search for printers itself
	 * (change cloud-hosting, design D5).
	 */
	public record PrintersView(List<PrinterView> printers, List<PrinterRepository.CategoryRef> unprintedCategories,
			boolean directPrinting) {
	}

	private PrinterView view(Printer p) {
		PrinterStatusMonitor.Status s = monitor.status(p);
		return new PrinterView(p.id(), p.name(), p.connection(), p.address(),
				p.connection() == Printer.Connection.ESCPOS ? p.escposPort() : null, p.deviceId(), p.paperWidth(),
				UsbView.of(p.usb()), p.printsTickets(), p.printsReceipts(), service.categories(p.id()), p.active(),
				s.state(), s.detail(), s.checkedAt(), service.stationsShowing(p.id()), null);
	}

	private PrinterView view(PrinterService.Saved saved) {
		return view(saved.printer()).withToken(saved.bridgeToken());
	}

	/**
	 * {@code address} is required for epos and escpos and ignored for usb. Without {@code connection},
	 * {@code port}, or {@code paperWidth}, a new printer is epos on 80 mm paper (escpos on port 9100) and an edit
	 * keeps the saved values. {@code usb} is required when a printer becomes a USB printer.
	 */
	public record PrinterRequest(@NotBlank @Size(max = 60) String name,
			@Size(max = 255) @Pattern(regexp = "\\s*((https?://)?[A-Za-z0-9.\\-\\[\\]:]+/?)?\\s*",
					message = "Enter an IP address or host name, optionally with port") String address,
			@Size(max = 60) String deviceId, Boolean printsTickets, Boolean printsReceipts, List<Long> categoryIds,
			Boolean active, String connection, Integer port, Integer paperWidth, @Valid UsbRequest usb,
			PrinterService.OpenTicketsChoice openTickets) {

		PrinterService.PrinterInput toInput() {
			return new PrinterService.PrinterInput(name, address, deviceId, Boolean.TRUE.equals(printsTickets),
					Boolean.TRUE.equals(printsReceipts), categoryIds, active == null || active,
					Printer.Connection.parse(connection), port, Printer.PaperWidth.of(paperWidth),
					usb == null ? null : usb.toIdentity());
		}

	}

	/** The USB printer as the device's browser or app reports it. */
	public record UsbRequest(@NotNull @Min(0) @Max(65535) Integer vendorId, @NotNull @Min(0) @Max(65535) Integer productId,
			@Size(max = 128) String serial) {

		Printer.UsbIdentity toIdentity() {
			return new Printer.UsbIdentity(vendorId, productId, serial);
		}

	}

	public record TestPrintView(boolean success, String error) {
	}

	/**
	 * {@code network} is the first three octets of a private network, e.g. "192.168.1", or one private address to
	 * check, e.g. "192.168.1.107"; empty means the admin's network.
	 */
	public record DiscoverRequest(String network) {
	}

	/** NETWORK: a /24 network was searched; ADDRESS: one address was checked. */
	public enum DiscoveryKind {

		NETWORK, ADDRESS

	}

	public record ConfiguredPrinterRef(long id, String name) {
	}

	/**
	 * A printer found by the search. {@code state} READY: ePOS-Print answers; EPOS_OFF: an Epson printer without
	 * ePOS-Print; ESCPOS_READY: an ESC/POS printer answering on port 9100 (add it with connection escpos); NO_ANSWER and NOT_EPSON only for configured printers and a checked address, with {@code reason}
	 * ("no connection", "no answer in time", "not an Epson printer"). {@code configuredPrinter} is set when a
	 * configured printer has this address.
	 */
	public record FoundPrinterView(String address, PrinterDiscovery.State state, String hint, String reason,
			ConfiguredPrinterRef configuredPrinter) {
	}

	/**
	 * {@code network} is the searched network (first three octets) or, for {@code kind} ADDRESS, the checked address.
	 * {@code retried} counts the printers that answered only on the second, more patient attempt.
	 */
	public record DiscoveryView(String network, DiscoveryKind kind, long durationMs, int retried,
			List<FoundPrinterView> printers) {
	}

	@GetMapping
	@Operation(summary = "List all printers",
			description = "unprintedCategories are the categories no active printer with tickets on prints. "
					+ "directPrinting false: a hosted installation that keeps tickets queued for a device in the "
					+ "restaurant and rejects test prints and printer searches.")
	public PrintersView list() {
		return new PrintersView(service.list().stream().map(this::view).toList(), service.unprintedCategories(),
				direct.enabled());
	}

	@PostMapping
	@ResponseStatus(HttpStatus.CREATED)
	@Operation(summary = "Add a printer",
			description = "printsTickets with categoryIds: prints the lines of those categories. printsReceipts: prints "
					+ "invoice receipts. A category may be assigned to several printers.")
	public PrinterView create(@Valid @RequestBody PrinterRequest r) {
		return view(service.create(r.toInput()));
	}

	private static final String OPEN_TICKETS_409 = "Without openTickets, a printer with open tickets (pending, or "
			+ "unclear and not resolved) answers 409 with code \"open-tickets\", pending, unclear, and suggestedTarget "
			+ "{id, name} or null (an active printer with the same address, else the one sharing the most categories), "
			+ "and nothing changes. redirect moves pending tickets to the target with its name and next number, and "
			+ "unclear tickets unchanged, without sending them. An invalid choice (target missing, inactive, or this "
			+ "printer; redirect without target; a ticket being printed right now) is also a 409. ";

	@PutMapping("/{id}")
	@Operation(summary = "Edit, deactivate, or reactivate a printer",
			description = "Without connection, port, or paperWidth the saved values stay. An inactive printer receives "
					+ "nothing. openTickets {action: redirect|discard, target} is "
					+ "only used when active changes from true to false. " + OPEN_TICKETS_409
					+ "discard fails pending tickets with \"no active printer\" and keeps unclear ones.")
	public PrinterView update(@PathVariable long id, @Valid @RequestBody PrinterRequest r) {
		return view(service.update(id, r.toInput(), r.openTickets()));
	}

	/** The USB printer on the calling device, when it differs from the saved one (e.g. a replaced printer). */
	public record PairRequest(@Valid UsbRequest usb) {
	}

	@PostMapping("/{id}/pair")
	@Operation(summary = "Pair a USB printer with the calling device",
			description = "Returns the printer with bridgeToken, shown only in this answer and when a USB printer is "
					+ "created; the calling device keeps it for its print bridge. The previously paired device's token "
					+ "stops working (401). 409 for printers that are not USB printers.")
	public PrinterView pair(@PathVariable long id, @Valid @RequestBody(required = false) PairRequest r) {
		return view(service.pair(id, r == null || r.usb() == null ? null : r.usb().toIdentity()));
	}

	@DeleteMapping("/{id}")
	@ResponseStatus(HttpStatus.NO_CONTENT)
	@Operation(summary = "Delete a printer",
			description = "Also a printer that printed before: its tickets keep its name. openTickets=redirect&target="
					+ "<id> or openTickets=discard. " + OPEN_TICKETS_409 + "discard fails pending tickets with "
					+ "\"printer was deleted\" and is rejected while the printer has unresolved unclear tickets.")
	public void delete(@PathVariable long id, @RequestParam(required = false) String openTickets,
			@RequestParam(required = false) Long target) {
		PrinterService.OpenTicketsChoice choice = openTickets == null ? null
				: new PrinterService.OpenTicketsChoice(PrinterService.OpenTicketsChoice.Action.parse(openTickets), target);
		service.delete(id, choice);
		monitor.forget(id);
	}

	@PostMapping("/{id}/test")
	@Operation(summary = "Print a test ticket now and report whether it worked",
			description = "A USB printer's test ticket is printed by its print bridge; the answer comes within 25 s, "
					+ "or at once with \"print bridge not connected\". 409 for network printers on a hosted "
					+ "installation (directPrinting false).")
	public TestPrintView testPrint(@PathVariable long id) {
		if (service.get(id).networked()) {
			direct.require(DirectPrinting.TEST_PRINT_OFF);
		}
		PrintResult result = service.testPrint(id);
		return new TestPrintView(result instanceof PrintResult.Printed, result.error());
	}

	@PostMapping("/discover")
	@Operation(summary = "Search a network for receipt printers, or check one address",
			description = "Probes the addresses .1 to .254 of one private /24 network over ePOS-Print and, at the same "
					+ "time, with an ESC/POS status request on port 9100 (state ESCPOS_READY), without printing, "
					+ "plus the addresses of all configured printers; addresses that do not answer in time are asked "
					+ "once more. Without network, the network of the calling device is searched, or the server's own "
					+ "network when the calling device is the server. A full private address checks only that "
					+ "address and tells why it is no usable printer. 409 while a search is running and on a hosted "
					+ "installation (directPrinting false).")
	public DiscoveryView discover(@RequestBody(required = false) DiscoverRequest r, HttpServletRequest request) {
		direct.require(DirectPrinting.SEARCH_OFF);
		DiscoveryNetwork.Target target = DiscoveryNetwork.resolve(r == null ? null : r.network(),
				request.getHeader("X-Forwarded-For"), request.getRemoteAddr(), localNetworks::networks);
		List<Printer> configured = service.list().stream().filter(p -> p.address() != null).toList();
		PrinterDiscovery.Result result = switch (target) {
			case DiscoveryNetwork.Target.Network n -> discovery.searchNetwork(n.value(),
					configured.stream().map(p -> Printer.host(p.address())).distinct().toList());
			case DiscoveryNetwork.Target.Single a -> discovery.checkAddress(a.value());
		};
		DiscoveryKind kind = target instanceof DiscoveryNetwork.Target.Single ? DiscoveryKind.ADDRESS
				: DiscoveryKind.NETWORK;
		return new DiscoveryView(target.value(), kind, result.durationMs(), result.retried(), result.printers()
			.stream()
			.map(f -> new FoundPrinterView(f.address(), f.state(), f.hint(), f.reason(), configured.stream()
				.filter(p -> Printer.host(p.address()).equals(Printer.host(f.address())))
				.findFirst()
				.map(p -> new ConfiguredPrinterRef(p.id(), p.name()))
				.orElse(null)))
			.toList());
	}

}
