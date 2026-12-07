package ch.paynesh.pos.support;

import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

import ch.paynesh.pos.printing.DiscoveryTargets;

/**
 * Points the printer search at fake printers on localhost: each network maps to the addresses set by the test, and
 * every network searched is recorded. Unknown networks have no addresses, so tests never probe the real LAN.
 */
public class FakeDiscoveryTargets extends DiscoveryTargets {

	private final Map<String, List<String>> hosts = new ConcurrentHashMap<>();

	public final List<String> searched = new java.util.concurrent.CopyOnWriteArrayList<>();

	public void set(String network, List<String> addresses) {
		hosts.put(network, addresses);
	}

	@Override
	public List<String> hosts(String network) {
		searched.add(network);
		return hosts.getOrDefault(network, List.of());
	}

	/** A checked address set like a network maps to its first fake address; others to a closed port, never the LAN. */
	@Override
	public String address(String address) {
		searched.add(address);
		List<String> mapped = hosts.get(address);
		return mapped == null || mapped.isEmpty() ? "127.0.0.1:1" : mapped.get(0);
	}

	/** Fake printers listen on localhost, which the real check would refuse. */
	@Override
	public boolean allowed(String host) {
		return true;
	}

	private final Map<String, Integer> escposPorts = new ConcurrentHashMap<>();

	/** Points the port-9100 probe of {@code host} at a fake ESC/POS printer on localhost {@code port}. */
	public void escpos(String host, int port) {
		escposPorts.put(host, port);
	}

	/** Unmapped hosts get a closed port on localhost, never the LAN. */
	@Override
	public java.net.InetSocketAddress escposAddress(String host) {
		return java.net.InetSocketAddress.createUnresolved("127.0.0.1", escposPorts.getOrDefault(host, 1));
	}

	public void reset() {
		hosts.clear();
		searched.clear();
		escposPorts.clear();
	}

}
