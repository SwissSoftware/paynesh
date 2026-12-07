package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;

import java.nio.file.Path;
import java.time.Duration;
import java.util.Base64;
import java.util.List;
import java.util.regex.Pattern;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;

import ch.paynesh.pos.printing.PrintResult;
import ch.paynesh.pos.settings.LogoStore;
import ch.paynesh.pos.support.FakeEposPrinter;
import ch.paynesh.pos.support.TestImages;

/** The ePOS-Print document and how printer answers are understood (design D3). */
class EposClientTest {

	@TempDir
	static Path imageDir;

	private static LogoStore logos;

	private final EposClient client = new EposClient(Duration.ofSeconds(1), Duration.ofMillis(400), logos());

	private static LogoStore logos() {
		if (logos == null) {
			logos = new LogoStore(imageDir);
		}
		return logos;
	}

	private static Printer printer(String address) {
		return new Printer(1, "Bar", address, "local_printer", true, false, true);
	}

	@Test
	void buildsTheEposDocumentWithLargeRowsFeedAndCut() {
		var ticket = new Ticket(List.of(new Ticket.Row(true, "Table 12"), new Ticket.Row(true, "1 x Käse & <Brot>"),
				new Ticket.Row(false, "----")));

		assertThat(EposClient.envelope(ticket)).isEqualTo("""
				<?xml version="1.0" encoding="utf-8"?>
				<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>\
				<epos-print xmlns="http://www.epson-pos.com/schemas/2011/03/epos-print">\
				<text lang="en" smooth="true"/>\
				<text dw="true" dh="true"/><text>Table 12&#10;</text><text>1 x Käse &amp; &lt;Brot&gt;&#10;</text>\
				<text dw="false" dh="false"/><text>----&#10;</text>\
				<feed line="3"/><cut type="feed"/></epos-print></s:Body></s:Envelope>""");
	}

	@Test
	void addressesTheServiceWithDeviceIdAndTimeout() {
		assertThat(client.uri(printer("192.168.1.50")))
			.hasToString("http://192.168.1.50/cgi-bin/epos/service.cgi?devid=local_printer&timeout=400");
		assertThat(client.uri(printer("https://bar.local:8443/")))
			.hasToString("https://bar.local:8443/cgi-bin/epos/service.cgi?devid=local_printer&timeout=400");
	}

	@Test
	void understandsRecordedAnswers() {
		assertThat(EposClient.parse(FakeEposPrinter.response(true, ""))).isInstanceOf(PrintResult.Printed.class);
		assertThat(EposClient.parse(FakeEposPrinter.response(false, "SOMETHING_NEW")))
			.isEqualTo(new PrintResult.Unclear("printer error SOMETHING_NEW" + EposClient.CHECK));
		assertThat(EposClient.parse("<html>not epos</html>")).isEqualTo(new PrintResult.Unclear(EposClient.NO_ANSWER));
		assertThat(EposClient.parse("<!DOCTYPE x [<!ENTITY e SYSTEM \"file:///etc/passwd\">]><response>&e;</response>"))
			.isEqualTo(new PrintResult.Unclear(EposClient.NO_ANSWER));
	}

	/** Every printer code lands in the category that decides whether the ticket waits, is unclear, or fails (D1). */
	@ParameterizedTest
	@CsvSource({ "EPTR_REC_EMPTY, NotPrinted, paper end", "EPTR_COVER_OPEN, NotPrinted, cover open",
			"EPTR_CUTTER, Unclear, cutter error", "EPTR_MECHANICAL, Unclear, mechanical error",
			"EPTR_AUTOMATICAL, Unclear, printer error (automatic recovery)",
			"EPTR_UNRECOVERABLE, Unclear, printer error (unrecoverable)",
			"PrintSystemError, Unclear, print system error", "EX_BADPORT, Unclear, printer port error",
			"EX_TIMEOUT, Unclear, printer timeout", "EX_SPOOLER, Unclear, printer spooler error",
			"EX_ENPC_TIMEOUT, Unclear, printer timeout",
			"DeviceNotFound, Failed, device ID not found on the printer", "SchemaError, Failed, invalid print data" })
	void mapsEveryPrinterCodeToItsCategory(String code, String category, String message) {
		PrintResult result = EposClient.parse(FakeEposPrinter.response(false, code));

		assertThat(result.getClass().getSimpleName()).isEqualTo(category);
		assertThat(result.error()).startsWith(message);
		if (result instanceof PrintResult.Unclear) {
			assertThat(result.error()).endsWith(EposClient.CHECK);
		}
	}

	@Test
	void unreachablePrinterPrintedNothing() {
		assertThat(client.print(printer("127.0.0.1:1"), ticket())).isEqualTo(new PrintResult.NotPrinted(EposClient.OFFLINE));
	}

	@Test
	void sendsTheDocumentAndReportsTheAnswer() throws Exception {
		try (var fake = new FakeEposPrinter()) {
			fake.answer(FakeEposPrinter.response(false, "EPTR_REC_EMPTY"));

			assertThat(client.print(printer(fake.address()), ticket())).isEqualTo(new PrintResult.NotPrinted("paper end"));
			assertThat(client.print(printer(fake.address()), ticket())).isInstanceOf(PrintResult.Printed.class);
			assertThat(fake.requests).hasSize(2).allSatisfy(r -> assertThat(r).contains("<text>Table 1&#10;</text>"));
			assertThat(fake.queries).allSatisfy(q -> assertThat(q).isEqualTo("devid=local_printer&timeout=400"));
		}
	}

	/** Epson's web server closes the connection on an h2c upgrade request (fix-epos-http-version). */
	@Test
	void talksPlainHttp11WithoutUpgrade() throws Exception {
		try (var fake = new FakeEposPrinter()) {
			assertThat(client.print(printer(fake.address()), ticket())).isInstanceOf(PrintResult.Printed.class);
			assertThat(fake.headers).hasSize(1)
				.allSatisfy(h -> assertThat(h).doesNotContainKeys("Upgrade", "Http2-settings", "HTTP2-Settings"));
		}
	}

	@Test
	void missingAnswerIsUnclear() throws Exception {
		try (var fake = new FakeEposPrinter()) {
			fake.answer(new FakeEposPrinter.Answer(200, FakeEposPrinter.SUCCESS, Duration.ofSeconds(2)));

			assertThat(client.print(printer(fake.address()), ticket())).isEqualTo(new PrintResult.Unclear(EposClient.NO_ANSWER));
		}
	}

	@Test
	void eposDisabledFails() throws Exception {
		try (var fake = new FakeEposPrinter()) {
			fake.answer(new FakeEposPrinter.Answer(404, "", Duration.ZERO));

			assertThat(client.print(printer(fake.address()), ticket()))
				.isEqualTo(new PrintResult.Failed("ePOS-Print is not enabled on the printer"));
		}
	}

	@Test
	void otherHttpErrorIsUnclear() throws Exception {
		try (var fake = new FakeEposPrinter()) {
			fake.answer(new FakeEposPrinter.Answer(500, "", Duration.ZERO));

			assertThat(client.print(printer(fake.address()), ticket()))
				.isEqualTo(new PrintResult.Unclear("printer answered HTTP 500" + EposClient.CHECK));
		}
	}

	// --- logo (change add-business-logo, design D6)

	private static final Pattern IMAGE = Pattern.compile(
			"<image width=\"(\\d+)\" height=\"(\\d+)\" color=\"color_1\" mode=\"mono\" align=\"center\">([A-Za-z0-9+/=]+)</image>");

	@Test
	void imageRowBecomesAMonoRasterOfAtMost384x200Dots() {
		String ref = logos().store(TestImages.png(1000, 250));
		var ticket = Ticket.builder().image(ref).large("Kosmetik Aurora").build();

		String xml = EposClient.envelope(ticket, client::raster);
		var m = IMAGE.matcher(xml);
		assertThat(m.find()).isTrue();
		int w = Integer.parseInt(m.group(1));
		int h = Integer.parseInt(m.group(2));
		assertThat(w).isEqualTo(384);
		assertThat(h).isEqualTo(96);
		assertThat(Base64.getDecoder().decode(m.group(3))).hasSize((w + 7) / 8 * h);
		assertThat(xml.indexOf("<image")).isLessThan(xml.indexOf("<text>Kosmetik Aurora"));
	}

	@Test
	void tallLogoIsLimitedTo200DotsHigh() {
		String ref = logos().store(TestImages.png(300, 900));
		var m = IMAGE.matcher(EposClient.envelope(Ticket.builder().image(ref).build(), client::raster));
		assertThat(m.find()).isTrue();
		assertThat(m.group(1)).isEqualTo("67");
		assertThat(m.group(2)).isEqualTo("200");
		assertThat(Base64.getDecoder().decode(m.group(3))).hasSize(9 * 200);
	}

	@Test
	void missingLogoFileIsSkipped() {
		var ticket = Ticket.builder().image("0123456789abcdef0123456789abcdef.png").large("Table 1").build();
		String xml = EposClient.envelope(ticket, client::raster);
		assertThat(xml).doesNotContain("<image").contains("<text>Table 1&#10;</text>");
	}

	@Test
	void receiptWithLogoIsAcceptedByThePrinter() throws Exception {
		String ref = logos().store(TestImages.png(500, 200));
		var receipt = Ticket.builder().image(ref).large("Kosmetik Aurora").normal("Bahnhofstrasse 1").build();
		try (var fake = new FakeEposPrinter()) {
			assertThat(client.print(printer(fake.address()), receipt)).isInstanceOf(PrintResult.Printed.class);
			assertThat(fake.printedTickets()).singleElement().satisfies(r -> assertThat(r).contains("<image width=\"384\""));
		}
	}

	private static Ticket ticket() {
		return new Ticket(List.of(new Ticket.Row(true, "Table 1")));
	}

	/** Change add-escpos-printers, design D2: the logo is at most 384 dots wide on 80 mm and 256 on 58 mm. */
	@Test
	void logoFitsThePaperWidth() {
		String ref = logos().store(TestImages.png(1000, 100));
		var rasters = new LogoRasters(logos());

		assertThat(rasters.raster(ref, Printer.PaperWidth.MM80)).get().extracting(MonoRaster::width).isEqualTo(384);
		assertThat(rasters.raster(ref, Printer.PaperWidth.MM58)).get().extracting(MonoRaster::width).isEqualTo(256);
	}

}
