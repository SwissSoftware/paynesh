package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;

import java.nio.file.Path;
import java.time.Duration;
import java.util.List;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import ch.paynesh.pos.settings.LogoStore;
import ch.paynesh.pos.support.FakeEscPosPrinter;

/** Change add-escpos-printers, design D3; spec ticket-printing "Printing to ESC/POS network printers". */
class EscPosNetworkClientTest {

	@TempDir
	static Path imageDir;

	private final EscPosNetworkClient client = new EscPosNetworkClient(Duration.ofSeconds(1), Duration.ofMillis(300),
			new EscPosEncoder(new LogoRasters(new LogoStore(imageDir))));

	private FakeEscPosPrinter fake;

	@AfterEach
	void stop() {
		if (fake != null) {
			fake.close();
		}
	}

	private FakeEscPosPrinter fake() throws Exception {
		fake = new FakeEscPosPrinter();
		return fake;
	}

	private static Printer printer(String host, int port) {
		return new Printer(1, "Kitchen", host, "local_printer", true, false, true, Printer.Connection.ESCPOS, port,
				Printer.PaperWidth.MM80, null);
	}

	private static Ticket ticket() {
		return new Ticket(List.of(new Ticket.Row(true, "KITCHEN 0142"), new Ticket.Row(true, "2 x Rösti")));
	}

	@Test
	void readyPrinterPrintsTheTicket() throws Exception {
		var p = fake();

		assertThat(client.print(printer(p.host(), p.port()), ticket())).isEqualTo(new PrintResult.Printed());

		assertThat(p.texts()).singleElement().satisfies(t -> assertThat(t).contains("KITCHEN 0142", "2 x Rösti"));
		assertThat(p.statusRequests).containsExactly(1, 2, 4, 4);
	}

	@Test
	void noListenerIsOfflineAndNothingIsSent() {
		assertThat(client.print(printer("127.0.0.1", 1), ticket()))
			.isEqualTo(new PrintResult.NotPrinted(EposClient.OFFLINE));
		assertThat(client.status(printer("127.0.0.1", 1))).isEqualTo(PrinterState.OFFLINE);
	}

	@Test
	void coverOpenSendsNothing() throws Exception {
		var p = fake();
		p.n1 = 0x1A;
		p.n2 = 0x16;

		assertThat(client.print(printer(p.host(), p.port()), ticket()))
			.isEqualTo(new PrintResult.NotPrinted("cover open"));
		assertThat(p.jobs).isEmpty();
		assertThat(PrinterState.from(new PrintResult.NotPrinted("cover open"))).isEqualTo(PrinterState.COVER_OPEN);
	}

	@Test
	void paperEndBeforeSendingSendsNothing() throws Exception {
		var p = fake();
		p.n4 = 0x72;

		assertThat(client.print(printer(p.host(), p.port()), ticket()))
			.isEqualTo(new PrintResult.NotPrinted("paper end"));
		assertThat(p.jobs).isEmpty();
	}

	@Test
	void paperEndAfterSendingIsUnclear() throws Exception {
		var p = fake();
		p.statusAfterData = 0x72;

		assertThat(client.print(printer(p.host(), p.port()), ticket()))
			.isEqualTo(new PrintResult.Unclear(EscPosNetworkClient.PAPER_END_WHILE_PRINTING));
	}

	@Test
	void connectionDroppedWhileSendingIsUnclear() throws Exception {
		var p = fake();
		p.dropAfterBytes = 10;

		assertThat(client.print(printer(p.host(), p.port()), ticket())).isInstanceOf(PrintResult.Unclear.class);
	}

	@Test
	void printerWithoutStatusAnswersIsSentAnyway() throws Exception {
		var p = fake();
		p.n1 = null;
		p.n2 = null;
		p.n4 = null;

		assertThat(client.print(printer(p.host(), p.port()), ticket())).isEqualTo(new PrintResult.Printed());
		assertThat(p.awaitJobs(1)).hasSize(1);
		assertThat(client.status(printer(p.host(), p.port()))).isEqualTo(PrinterState.READY);
	}

	@Test
	void idleStatusReportsTheCause() throws Exception {
		var p = fake();
		p.n4 = 0x1E;
		assertThat(client.status(printer(p.host(), p.port()))).isEqualTo(PrinterState.PAPER_NEAR_END);
		p.n4 = 0x12;
		p.n1 = 0x1A;
		p.n2 = 0x16;
		assertThat(client.status(printer(p.host(), p.port()))).isEqualTo(PrinterState.COVER_OPEN);
	}

}
