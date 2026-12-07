package ch.paynesh.pos.printing;

/**
 * What happened to a ticket sent to a printer, for every transport (design D1 of harden-printing-for-events; change
 * add-escpos-printers, design D1). {@link NotPrinted}: the printer certainly printed nothing and will be able to
 * later, so waiting is safe. {@link Unclear}: it may have printed, so it must not be sent again automatically.
 * {@link Failed}: it certainly did not print and cannot without a configuration change.
 */
public sealed interface PrintResult {

	/** The error to show, or null when printed. */
	String error();

	record Printed() implements PrintResult {

		@Override
		public String error() {
			return null;
		}

	}

	record NotPrinted(String error) implements PrintResult {
	}

	record Unclear(String error) implements PrintResult {
	}

	record Failed(String error) implements PrintResult {
	}

}
