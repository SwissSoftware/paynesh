package ch.paynesh.pos.printing;

/**
 * How the server itself prints to a network printer (change add-escpos-printers, design D1): Epson ePOS-Print or raw
 * ESC/POS. USB printers have no transport on the server; their print bridge fetches the jobs.
 */
public interface PrinterTransport {

	/** Sends the ticket and tells what happened; never throws for printer or network problems. */
	PrintResult print(Printer printer, Ticket ticket);

	/** The printer's state while it has nothing to print, without printing anything. */
	PrinterState status(Printer printer);

}
