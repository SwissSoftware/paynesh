package ch.paynesh.pos.printing;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.CharsetEncoder;
import java.nio.charset.CodingErrorAction;
import java.util.Optional;
import java.util.function.Function;

import org.springframework.stereotype.Component;

/**
 * Renders a ticket as ESC/POS bytes for network and USB printers (change add-escpos-printers, design D2): initialise,
 * cancel Chinese mode ({@code FS .}, which clones like the TD80 start in), code page 850 (German, French, and Italian
 * letters; it has no euro sign, so "€" prints as "EUR"; other characters print as "?"), each text row
 * in large (double width and height) or normal size, the logo as a centered raster image in bands of at most 128
 * rows, then feed and cut.
 */
@Component
public class EscPosEncoder {

	static final byte ESC = 0x1B;

	static final byte GS = 0x1D;

	static final byte FS = 0x1C;

	static final byte LF = 0x0A;

	/**
	 * ESC t 2: code page 850 (PC850, Multilingual Latin I). The TD80 prints wrong letters with ESC t 19 (PC858 in
	 * Epson's numbering) but right ones with PC850, which Epson numbers the same (task 2.4).
	 */
	static final int CODE_PAGE_850 = 2;

	/** The most raster rows sent in one {@code GS v 0}; cheap printers have small buffers. */
	static final int BAND_ROWS = 128;

	/** Double width and height ({@code GS ! 0x11}), or normal ({@code GS ! 0x00}). */
	static final int SIZE_LARGE = 0x11;

	static final int SIZE_NORMAL = 0x00;

	/** Rows fed before cutting, as verified on the TD80. */
	static final int FEED_LINES = 3;

	private static final Charset CP850 = Charset.forName("IBM850");

	private final LogoRasters rasters;

	public EscPosEncoder(LogoRasters rasters) {
		this.rasters = rasters;
	}

	/** The ticket for a printer with {@code paper}, with the logo scaled to fit it. */
	public byte[] encode(Ticket ticket, Printer.PaperWidth paper) {
		return encode(ticket, ref -> rasters.raster(ref, paper));
	}

	/** The ticket; image rows whose raster is missing in {@code rasters} are skipped. */
	static byte[] encode(Ticket ticket, Function<String, Optional<MonoRaster>> rasters) {
		var out = new ByteArrayOutputStream();
		out.writeBytes(new byte[] { ESC, '@', FS, '.', ESC, 't', CODE_PAGE_850 });
		for (Ticket.Row row : ticket.rows()) {
			if (row.isImage()) {
				rasters.apply(row.imageRef()).ifPresent(r -> image(out, r));
				continue;
			}
			out.writeBytes(new byte[] { GS, '!', (byte) (row.large() ? SIZE_LARGE : SIZE_NORMAL) });
			out.writeBytes(text(row.text()));
			out.write(LF);
		}
		out.writeBytes(new byte[] { GS, '!', SIZE_NORMAL, ESC, 'd', FEED_LINES, GS, 'V', 65, 0 });
		return out.toByteArray();
	}

	/** {@code text} in code page 850; "€" becomes "EUR", other characters it lacks become "?". */
	static byte[] text(String text) {
		CharsetEncoder encoder = CP850.newEncoder()
			.onMalformedInput(CodingErrorAction.REPLACE)
			.onUnmappableCharacter(CodingErrorAction.REPLACE)
			.replaceWith(new byte[] { '?' });
		try {
			ByteBuffer bytes = encoder.encode(CharBuffer.wrap(text.replace("€", "EUR")));
			byte[] result = new byte[bytes.remaining()];
			bytes.get(result);
			return result;
		}
		catch (CharacterCodingException ex) {
			throw new IllegalStateException("Replacing encoder failed", ex);
		}
	}

	/**
	 * The raster centered ({@code ESC a 1}), as {@code GS v 0} bands of at most {@link #BAND_ROWS} rows, then left
	 * aligned again.
	 */
	private static void image(ByteArrayOutputStream out, MonoRaster raster) {
		int bytesPerRow = (raster.width() + 7) / 8;
		out.writeBytes(new byte[] { ESC, 'a', 1 });
		for (int top = 0; top < raster.height(); top += BAND_ROWS) {
			int rows = Math.min(BAND_ROWS, raster.height() - top);
			out.writeBytes(new byte[] { GS, 'v', '0', 0, (byte) (bytesPerRow & 0xFF), (byte) (bytesPerRow >> 8),
					(byte) (rows & 0xFF), (byte) (rows >> 8) });
			out.write(raster.data(), top * bytesPerRow, rows * bytesPerRow);
		}
		out.writeBytes(new byte[] { ESC, 'a', 0 });
	}

}
