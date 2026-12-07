package ch.paynesh.pos.printing;

import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.UnknownHostException;
import java.util.List;
import java.util.stream.IntStream;

import org.springframework.stereotype.Component;

/**
 * The addresses the printer search probes for a network (add-printer-discovery, design D1), and which configured
 * printer addresses it may probe besides (improve-printer-discovery, design D2). Tests replace it to point the search
 * at fake printers on localhost.
 */
@Component
public class DiscoveryTargets {

	/** {@code network} is the first three octets, e.g. "192.168.1"; the result is ".1" to ".254" in order. */
	public List<String> hosts(String network) {
		return IntStream.rangeClosed(1, 254).mapToObj(i -> network + "." + i).toList();
	}

	/**
	 * Where the search asks for ESC/POS status on {@code host} (an address the HTTP probe uses, optionally with port):
	 * the same host on port 9100 (change add-escpos-printers, design D11).
	 */
	public InetSocketAddress escposAddress(String host) {
		String name = host.startsWith("[") ? host.replaceFirst("]:\\d+$", "]") : host.replaceFirst(":\\d+$", "");
		return InetSocketAddress.createUnresolved(name, Printer.DEFAULT_ESCPOS_PORT);
	}

	/** The host to probe when the admin checks the single {@code address}; the address itself. */
	public String address(String address) {
		return address;
	}

	/**
	 * Whether a configured printer's {@code host} (from {@link Printer#host}, optionally with port) may be probed: only
	 * if it is, or resolves to, a private IPv4 address, so the search never probes outside the restaurant.
	 */
	public boolean allowed(String host) {
		String name = host.startsWith("[") ? host : host.replaceFirst(":\\d+$", "");
		if (name.isEmpty() || name.startsWith("[")) {
			return false;
		}
		try {
			for (InetAddress address : InetAddress.getAllByName(name)) {
				byte[] b = address.getAddress();
				if (b.length != 4 || !DiscoveryNetwork.isPrivate(
						new int[] { b[0] & 0xff, b[1] & 0xff, b[2] & 0xff, b[3] & 0xff })) {
					return false;
				}
			}
			return true;
		}
		catch (UnknownHostException | SecurityException ex) {
			return false;
		}
	}

}
