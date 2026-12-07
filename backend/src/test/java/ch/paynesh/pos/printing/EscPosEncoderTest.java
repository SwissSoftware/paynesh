package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;

import java.io.ByteArrayOutputStream;
import java.util.HexFormat;
import java.util.List;
import java.util.Optional;

import org.junit.jupiter.api.Test;

/** Change add-escpos-printers, design D2; spec ticket-printing "ESC/POS ticket content". */
class EscPosEncoderTest {

	private static final HexFormat HEX = HexFormat.ofDelimiter(" ").withUpperCase();

	private static final String INIT = "1B 40 1C 2E 1B 74 02";

	private static final String LARGE = "1D 21 11";

	private static final String NORMAL = "1D 21 00";

	private static final String FEED_AND_CUT = "1D 21 00 1B 64 03 1D 56 41 00";

	private static String hex(byte[] bytes) {
		return HEX.formatHex(bytes);
	}

	private static String hex(String ascii) {
		return hex(ascii.getBytes(java.nio.charset.StandardCharsets.US_ASCII));
	}

	@Test
	void largeTicketNumberThenNormalRowsThenFeedAndCut() {
		var ticket = new Ticket(List.of(new Ticket.Row(true, "KITCHEN 0142"), new Ticket.Row(false, "--"),
				new Ticket.Row(true, "2 x Pizza")));

		byte[] bytes = EscPosEncoder.encode(ticket, ref -> Optional.empty());

		assertThat(hex(bytes)).isEqualTo(String.join(" ", INIT, LARGE, hex("KITCHEN 0142"), "0A", NORMAL, hex("--"),
				"0A", LARGE, hex("2 x Pizza"), "0A", FEED_AND_CUT));
	}

	@Test
	void umlautsAndAccentsUseCodePage850AndEuroPrintsAsEur() {
		assertThat(hex(EscPosEncoder.text("ä ö ü é è à"))).isEqualTo("84 20 94 20 81 20 82 20 8A 20 85");
		assertThat(new String(EscPosEncoder.text("Gutschein € 20"), java.nio.charset.StandardCharsets.US_ASCII))
			.isEqualTo("Gutschein EUR 20");
		assertThat(hex(EscPosEncoder.text("Rösti, Café crème"))).isEqualTo(
				hex("R") + " 94 " + hex("sti, Caf") + " 82 " + hex(" cr") + " 8A " + hex("me"));
		assertThat(hex(EscPosEncoder.text("ÄÖÜç"))).isEqualTo("8E 99 9A 87");
	}

	@Test
	void unmappableCharactersPrintAsQuestionMarks() {
		assertThat(new String(EscPosEncoder.text("Pho → 🍜 ok"), java.nio.charset.StandardCharsets.US_ASCII))
			.isEqualTo("Pho ? ? ok");
	}

	@Test
	void logoIsCenteredAndSplitIntoBandsOfAtMost128Rows() {
		// 20 dots wide (3 bytes per row), 300 rows: bands of 128, 128, and 44 rows.
		byte[] data = new byte[3 * 300];
		for (int i = 0; i < data.length; i++) {
			data[i] = (byte) i;
		}
		var raster = new MonoRaster(20, 300, data);
		var ticket = new Ticket(List.of(Ticket.Row.image("logo.png"), new Ticket.Row(true, "Hi")));

		byte[] bytes = EscPosEncoder.encode(ticket, ref -> Optional.of(raster));

		var expected = new ByteArrayOutputStream();
		expected.writeBytes(HEX.parseHex(INIT + " 1B 61 01"));
		int[][] bands = { { 0, 128 }, { 128, 128 }, { 256, 44 } };
		for (int[] band : bands) {
			expected.writeBytes(HEX.parseHex("1D 76 30 00 03 00 " + HEX.toHexDigits((byte) band[1]) + " 00"));
			expected.write(data, band[0] * 3, band[1] * 3);
		}
		expected.writeBytes(HEX.parseHex("1B 61 00 " + LARGE + " " + hex("Hi") + " 0A " + FEED_AND_CUT));
		assertThat(hex(bytes)).isEqualTo(hex(expected.toByteArray()));
	}

	@Test
	void missingLogoIsSkipped() {
		var ticket = new Ticket(List.of(Ticket.Row.image("gone.png"), new Ticket.Row(false, "x")));

		assertThat(hex(EscPosEncoder.encode(ticket, ref -> Optional.empty())))
			.isEqualTo(String.join(" ", INIT, NORMAL, hex("x"), "0A", FEED_AND_CUT));
	}

}
