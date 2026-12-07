package ch.paynesh.pos.printing;

import java.time.Duration;
import java.util.Base64;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Test prints on USB printers (change add-escpos-printers, design D8): the admin's request waits while the printer's
 * next poll hands the test ticket to its bridge and the bridge reports the result. In memory: one server process per
 * installation, and a lost test print is simply tried again.
 */
@Component
public class BridgeTestPrints {

	static final String NOT_CONNECTED = PrinterStatusMonitor.BRIDGE_NOT_CONNECTED;

	static final String NO_ANSWER = "no answer from print bridge";

	/** A test ticket for the bridge: its id and the ESC/POS bytes in base64. */
	public record TestDelivery(String id, String data) {
	}

	private record Slot(String id, byte[] data, CompletableFuture<PrintResult> result, AtomicBoolean handedOut) {
	}

	private final Map<Long, Slot> slots = new ConcurrentHashMap<>();

	private final PrinterStatusMonitor monitor;

	private final Duration wait;

	public BridgeTestPrints(PrinterStatusMonitor monitor,
			@Value("${pos.printing.bridge-test-timeout:25s}") Duration wait) {
		this.monitor = monitor;
		this.wait = wait;
	}

	/** Has the bridge print {@code data} and waits for its result; at once when no bridge is connected. */
	public PrintResult print(long printerId, byte[] data) {
		if (!monitor.bridgeConnected(printerId)) {
			return new PrintResult.NotPrinted(NOT_CONNECTED);
		}
		var slot = new Slot(UUID.randomUUID().toString(), data, new CompletableFuture<>(), new AtomicBoolean());
		if (slots.putIfAbsent(printerId, slot) != null) {
			return new PrintResult.NotPrinted("a test print is already running");
		}
		try {
			return slot.result().get(wait.toMillis(), TimeUnit.MILLISECONDS);
		}
		catch (TimeoutException ex) {
			return new PrintResult.Unclear(NO_ANSWER);
		}
		catch (InterruptedException ex) {
			Thread.currentThread().interrupt();
			return new PrintResult.Unclear(NO_ANSWER);
		}
		catch (ExecutionException ex) {
			return new PrintResult.Unclear(NO_ANSWER);
		}
		finally {
			slots.remove(printerId, slot);
		}
	}

	/** The waiting test ticket of the printer, handed out once. */
	public Optional<TestDelivery> take(long printerId) {
		Slot slot = slots.get(printerId);
		if (slot == null || !slot.handedOut().compareAndSet(false, true)) {
			return Optional.empty();
		}
		return Optional.of(new TestDelivery(slot.id(), Base64.getEncoder().encodeToString(slot.data())));
	}

	/** The bridge's result for test print {@code id}; false when no admin waits for it any more. */
	public boolean complete(long printerId, String id, PrintResult result) {
		Slot slot = slots.get(printerId);
		return slot != null && slot.id().equals(id) && slot.result().complete(result);
	}

}
