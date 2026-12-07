package ch.paynesh.pos.support;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * An ESC/POS printer on localhost (change add-escpos-printers, task 3.1): answers {@code DLE EOT 1/2/4} with the
 * configured bytes (null: no answer) and records the print data of each connection, without the status requests.
 * {@link #statusAfterData} changes the {@code DLE EOT 4} answer once print data arrived; {@link #dropAfterBytes}
 * closes the connection after that many data bytes.
 */
public class FakeEscPosPrinter implements AutoCloseable {

	public volatile Integer n1 = 0x12;

	public volatile Integer n2 = 0x12;

	public volatile Integer n4 = 0x12;

	public volatile Integer statusAfterData;

	public volatile int dropAfterBytes = -1;

	/** Print data per connection that sent any. */
	public final List<byte[]> jobs = new CopyOnWriteArrayList<>();

	public final List<Integer> statusRequests = new CopyOnWriteArrayList<>();

	private final ServerSocket server;

	private final ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor();

	public FakeEscPosPrinter() throws IOException {
		server = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
		executor.submit(this::accept);
	}

	public String host() {
		return "127.0.0.1";
	}

	public int port() {
		return server.getLocalPort();
	}

	/** Waits up to 2 s until {@code count} connections with print data have closed; returns the jobs. */
	public List<byte[]> awaitJobs(int count) throws InterruptedException {
		long until = System.nanoTime() + 2_000_000_000L;
		while (jobs.size() < count && System.nanoTime() < until) {
			Thread.sleep(10);
		}
		return jobs;
	}

	/** The data of the jobs as text in code page 850, for content checks; waits for at least one. */
	public List<String> texts() throws InterruptedException {
		awaitJobs(1);
		return jobs.stream().map(b -> new String(b, java.nio.charset.Charset.forName("IBM850"))).toList();
	}

	private void accept() {
		while (!server.isClosed()) {
			try {
				Socket socket = server.accept();
				executor.submit(() -> serve(socket));
			}
			catch (IOException ex) {
				return;
			}
		}
	}

	private void serve(Socket socket) {
		var data = new ByteArrayOutputStream();
		try (socket) {
			InputStream in = socket.getInputStream();
			OutputStream out = socket.getOutputStream();
			int b;
			while ((b = in.read()) >= 0) {
				if (b == 0x10) {
					int eot = in.read();
					int n = in.read();
					if (eot == 0x04) {
						statusRequests.add(n);
						Integer answer = switch (n) {
							case 1 -> n1;
							case 2 -> n2;
							default -> data.size() > 0 && statusAfterData != null ? statusAfterData : n4;
						};
						if (answer != null) {
							out.write(answer);
							out.flush();
						}
						continue;
					}
					data.write(b);
					data.write(eot);
					data.write(n);
				}
				else {
					data.write(b);
				}
				if (dropAfterBytes >= 0 && data.size() >= dropAfterBytes) {
					socket.setSoLinger(true, 0);
					return;
				}
			}
		}
		catch (IOException ex) {
			// The client went away.
		}
		finally {
			if (data.size() > 0) {
				jobs.add(data.toByteArray());
			}
		}
	}

	@Override
	public void close() {
		try {
			server.close();
		}
		catch (IOException ex) {
			// ignore
		}
		executor.shutdownNow();
	}

}
