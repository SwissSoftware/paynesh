package ch.paynesh.pos.printing;

import java.net.Inet4Address;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.net.SocketException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

import org.springframework.stereotype.Component;

/**
 * The private /24 networks this server is connected to (improve-printer-discovery, design D4). Used when the admin's
 * device is the server itself, e.g. the app on localhost or a phone through {@code adb reverse}. Tests replace it.
 */
@Component
public class LocalNetworks {

	/** Interface names of container bridges and virtual machines; they never lead to the restaurant's printers. */
	private static final List<String> SKIPPED = List.of("docker", "br-", "veth", "bridge", "vmnet", "vboxnet");

	/** One interface address as far as the choice needs it. */
	record Candidate(String interfaceName, boolean up, boolean loopback, boolean virtual, boolean pointToPoint,
			byte[] ipv4, int prefixLength) {
	}

	/** The networks as first three octets, e.g. "192.168.1", in interface order, without duplicates. */
	public List<String> networks() {
		List<Candidate> candidates = new ArrayList<>();
		try {
			for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
				for (InterfaceAddress a : ni.getInterfaceAddresses()) {
					if (a.getAddress() instanceof Inet4Address v4) {
						candidates.add(new Candidate(ni.getName(), ni.isUp(), ni.isLoopback(), ni.isVirtual(),
								ni.isPointToPoint(), v4.getAddress(), a.getNetworkPrefixLength()));
					}
				}
			}
		}
		catch (SocketException | NullPointerException ex) {
			return List.of();
		}
		return choose(candidates);
	}

	static List<String> choose(List<Candidate> candidates) {
		Set<String> networks = new LinkedHashSet<>();
		for (Candidate c : candidates) {
			String name = c.interfaceName().toLowerCase(Locale.ROOT);
			if (!c.up() || c.loopback() || c.virtual() || c.pointToPoint() || c.prefixLength() < 16
					|| SKIPPED.stream().anyMatch(name::startsWith)) {
				continue;
			}
			int[] o = { c.ipv4()[0] & 0xff, c.ipv4()[1] & 0xff, c.ipv4()[2] & 0xff, c.ipv4()[3] & 0xff };
			if (DiscoveryNetwork.isPrivate(o)) {
				networks.add(o[0] + "." + o[1] + "." + o[2]);
			}
		}
		return List.copyOf(networks);
	}

}
