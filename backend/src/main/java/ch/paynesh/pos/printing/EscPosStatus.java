package ch.paynesh.pos.printing;

/**
 * Reads ESC/POS real-time status bytes (change add-escpos-printers, design D3): the answers to {@code DLE EOT 1}
 * (printer), {@code 2} (offline cause), and {@code 4} (paper sensors). A byte is valid when
 * {@code (b & 0x93) == 0x12}; invalid bytes and missing answers (null) tell nothing. The same table is implemented
 * in the app's print bridge; both test against {@code testdata/escpos_status_vectors.json}.
 */
public final class EscPosStatus {

	/** {@code DLE EOT n}. */
	static byte[] request(int n) {
		return new byte[] { 0x10, 0x04, (byte) n };
	}

	private EscPosStatus() {
	}

	public static boolean valid(Integer b) {
		return b != null && (b & 0x93) == 0x12;
	}

	/**
	 * The state the answers mean: cover open, paper end, and offline stop printing; paper near end prints anyway.
	 * UNKNOWN when no answer is valid.
	 */
	public static PrinterState interpret(Integer n1, Integer n2, Integer n4) {
		boolean any = false;
		boolean offline = false;
		boolean cover = false;
		boolean paperEnd = false;
		boolean nearEnd = false;
		if (valid(n1)) {
			any = true;
			offline = (n1 & 0x08) != 0;
		}
		if (valid(n2)) {
			any = true;
			cover = (n2 & 0x04) != 0;
			paperEnd = (n2 & 0x20) != 0;
		}
		if (valid(n4)) {
			any = true;
			paperEnd |= (n4 & 0x60) != 0;
			nearEnd = (n4 & 0x0C) != 0;
		}
		if (!any) {
			return PrinterState.UNKNOWN;
		}
		if (cover) {
			return PrinterState.COVER_OPEN;
		}
		if (paperEnd) {
			return PrinterState.PAPER_END;
		}
		if (offline) {
			return PrinterState.OFFLINE;
		}
		return nearEnd ? PrinterState.PAPER_NEAR_END : PrinterState.READY;
	}

	/** Whether nothing may be sent in this state. */
	public static boolean blocks(PrinterState state) {
		return state == PrinterState.OFFLINE || state == PrinterState.COVER_OPEN || state == PrinterState.PAPER_END;
	}

	/** The waiting reason for a blocking state, as the worker and {@link PrinterState#from} use it. */
	public static String reason(PrinterState state) {
		return switch (state) {
			case COVER_OPEN -> "cover open";
			case PAPER_END -> "paper end";
			default -> EposClient.OFFLINE;
		};
	}

}
