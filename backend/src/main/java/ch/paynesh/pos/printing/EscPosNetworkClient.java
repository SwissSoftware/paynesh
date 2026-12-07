package ch.paynesh.pos.printing;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.time.Duration;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Prints to an ESC/POS printer over raw TCP (change add-escpos-printers, design D3). Per job: connect, ask the
 * real-time status, send nothing when the printer is offline, out of paper, or has its cover open; else send all
 * bytes and ask the paper status again. ESC/POS has no "this document was printed" answer: "all bytes accepted and no
 * error afterwards" counts as printed.
 */
@Component
public class EscPosNetworkClient implements PrinterTransport {

	static final String PAPER_END_WHILE_PRINTING = "paper end while printing" + EposClient.CHECK;

	private static final int CHUNK = 4096;

	private final Duration connectTimeout;

	private final Duration statusTimeout;

	private final EscPosEncoder encoder;

	public EscPosNetworkClient(@Value("${pos.printing.connect-timeout:3s}") Duration connectTimeout,
			@Value("${pos.printing.escpos-status-timeout:1s}") Duration statusTimeout, EscPosEncoder encoder) {
		this.connectTimeout = connectTimeout;
		this.statusTimeout = statusTimeout;
		this.encoder = encoder;
	}

	@Override
	public PrintResult print(Printer printer, Ticket ticket) {
		byte[] data = encoder.encode(ticket, printer.paperWidth());
		Socket socket;
		try {
			socket = connect(printer);
		}
		catch (IOException | IllegalArgumentException ex) {
			return new PrintResult.NotPrinted(EposClient.OFFLINE);
		}
		try (socket) {
			InputStream in = socket.getInputStream();
			OutputStream out = socket.getOutputStream();
			PrinterState before;
			try {
				before = status(in, out);
			}
			catch (IOException ex) {
				// The connection broke before any print data was sent.
				return new PrintResult.NotPrinted(EposClient.OFFLINE);
			}
			if (EscPosStatus.blocks(before)) {
				return new PrintResult.NotPrinted(EscPosStatus.reason(before));
			}
			try {
				for (int from = 0; from < data.length; from += CHUNK) {
					out.write(data, from, Math.min(CHUNK, data.length - from));
				}
				out.flush();
			}
			catch (IOException ex) {
				// Part of the ticket may have reached the printer.
				return new PrintResult.Unclear(EposClient.NO_ANSWER);
			}
			Integer paper;
			try {
				paper = ask(in, out, 4);
			}
			catch (IOException ex) {
				// A printer that answered before and fails now may have stopped while printing.
				return before == PrinterState.UNKNOWN ? new PrintResult.Printed()
						: new PrintResult.Unclear(EposClient.NO_ANSWER);
			}
			if (EscPosStatus.interpret(null, null, paper) == PrinterState.PAPER_END) {
				return new PrintResult.Unclear(PAPER_END_WHILE_PRINTING);
			}
			return new PrintResult.Printed();
		}
		catch (IOException ex) {
			// Closing failed after the outcome was decided above.
			return new PrintResult.Unclear(EposClient.NO_ANSWER);
		}
	}

	/** The state from the three status requests; OFFLINE when the printer cannot be connected to. */
	@Override
	public PrinterState status(Printer printer) {
		try (Socket socket = connect(printer)) {
			PrinterState state = status(socket.getInputStream(), socket.getOutputStream());
			// Some printers do not answer status requests over TCP; accepting the connection is all they tell.
			return state == PrinterState.UNKNOWN ? PrinterState.READY : state;
		}
		catch (IOException | IllegalArgumentException ex) {
			return PrinterState.OFFLINE;
		}
	}

	private Socket connect(Printer printer) throws IOException {
		var socket = new Socket();
		try {
			socket.connect(new InetSocketAddress(printer.address().trim(), printer.escposPort()),
					(int) connectTimeout.toMillis());
			socket.setSoTimeout((int) statusTimeout.toMillis());
			socket.setTcpNoDelay(true);
			return socket;
		}
		catch (IOException | RuntimeException ex) {
			socket.close();
			throw ex;
		}
	}

	private PrinterState status(InputStream in, OutputStream out) throws IOException {
		Integer n1 = ask(in, out, 1);
		if (n1 == null) {
			// No answer to the first request: the printer does not answer on TCP; do not wait for the others.
			return PrinterState.UNKNOWN;
		}
		return EscPosStatus.interpret(n1, ask(in, out, 2), ask(in, out, 4));
	}

	/** Sends {@code DLE EOT n} and reads one byte; null when none comes in time. */
	private static Integer ask(InputStream in, OutputStream out, int n) throws IOException {
		out.write(EscPosStatus.request(n));
		out.flush();
		try {
			int b = in.read();
			if (b < 0) {
				throw new IOException("connection closed by printer");
			}
			return b;
		}
		catch (SocketTimeoutException ex) {
			return null;
		}
	}

}
