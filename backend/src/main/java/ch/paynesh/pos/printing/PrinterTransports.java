package ch.paynesh.pos.printing;

import org.springframework.stereotype.Component;

/** Picks the transport of a printer by its connection (change add-escpos-printers, design D1). */
@Component
public class PrinterTransports {

	private final EposClient epos;

	private final EscPosNetworkClient escpos;

	public PrinterTransports(EposClient epos, EscPosNetworkClient escpos) {
		this.epos = epos;
		this.escpos = escpos;
	}

	/** The transport of a network printer; USB printers have none (their print bridge prints). */
	public PrinterTransport of(Printer printer) {
		return switch (printer.connection()) {
			case EPOS -> epos;
			case ESCPOS -> escpos;
			case USB -> throw new IllegalArgumentException("USB printers are printed by their print bridge");
		};
	}

}
