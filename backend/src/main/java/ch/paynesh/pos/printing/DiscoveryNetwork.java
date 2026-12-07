package ch.paynesh.pos.printing;

import java.util.List;
import java.util.function.Supplier;
import java.util.regex.Pattern;

import ch.paynesh.pos.common.ApiException;

/**
 * What the printer search covers (add-printer-discovery, design D3; improve-printer-discovery, design D3, D4): the
 * /24 network or single address the admin entered, else the network of the admin's device, or of this server when the
 * admin's device is the server itself. Only private networks are searched, so the server never probes addresses
 * outside the restaurant.
 */
final class DiscoveryNetwork {

	/** A /24 network as its first three octets, e.g. "192.168.1", or one address, e.g. "192.168.1.107". */
	sealed interface Target {

		String value();

		record Network(String value) implements Target {
		}

		record Single(String value) implements Target {
		}

	}

	private static final Pattern NETWORK = Pattern.compile("(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})");

	private static final Pattern ADDRESS = Pattern.compile("(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})");

	static final String FIELD = "network";

	static final String INVALID = "Enter a private network (e.g. 192.168.1) or a printer address (e.g. 192.168.1.107)";

	static final String UNKNOWN = "Enter the network to search, e.g. 192.168.1";

	/** The member of the 400 problem response that lists this server's networks to choose from. */
	static final String NETWORKS = "networks";

	private DiscoveryNetwork() {
	}

	/**
	 * What to search.
	 * @param given what the admin entered, or null/blank
	 * @param forwardedFor the {@code X-Forwarded-For} header set by the reverse proxy, or null
	 * @param remoteAddress the address of the connection
	 * @param localNetworks this server's private networks, asked only when the admin's device is the server itself
	 */
	static Target resolve(String given, String forwardedFor, String remoteAddress,
			Supplier<List<String>> localNetworks) {
		if (given != null && !given.isBlank()) {
			String g = given.trim();
			var network = NETWORK.matcher(g);
			if (network.matches() && isPrivate(octets(network, 3))) {
				return new Target.Network(g);
			}
			var address = ADDRESS.matcher(g);
			if (address.matches() && isPrivate(octets(address, 4))) {
				return new Target.Single(g);
			}
			throw ApiException.validation(FIELD, INVALID);
		}
		String client = remoteAddress;
		if (forwardedFor != null && !forwardedFor.isBlank()) {
			String[] hops = forwardedFor.split(",");
			client = hops[hops.length - 1].trim();
		}
		if (isLoopback(client)) {
			return ownNetwork(localNetworks.get());
		}
		var m = client == null ? null : ADDRESS.matcher(client);
		if (m == null || !m.matches()) {
			throw ApiException.validation(FIELD, UNKNOWN);
		}
		int[] o = octets(m, 4);
		if (!isPrivate(o)) {
			throw ApiException.validation(FIELD, UNKNOWN);
		}
		return new Target.Network(o[0] + "." + o[1] + "." + o[2]);
	}

	/** The server's only network; with several, the admin chooses (design D4). */
	private static Target ownNetwork(List<String> networks) {
		if (networks.size() == 1) {
			return new Target.Network(networks.get(0));
		}
		if (networks.isEmpty()) {
			throw ApiException.validation(FIELD, UNKNOWN);
		}
		throw ApiException.validation(FIELD, "Enter the network to search, e.g. " + String.join(" or ", networks))
			.with(NETWORKS, networks);
	}

	static boolean isLoopback(String client) {
		if (client == null) {
			return false;
		}
		String c = client.trim();
		return c.startsWith("127.") || c.equals("::1") || c.equals("0:0:0:0:0:0:0:1") || c.equals("[::1]");
	}

	private static int[] octets(java.util.regex.Matcher m, int count) {
		int[] o = new int[count];
		for (int i = 0; i < count; i++) {
			o[i] = Integer.parseInt(m.group(i + 1));
		}
		return o;
	}

	/** 10.0.0.0/8, 172.16.0.0/12, or 192.168.0.0/16, with every octet 0 to 255. */
	static boolean isPrivate(int[] o) {
		for (int x : o) {
			if (x > 255) {
				return false;
			}
		}
		return o[0] == 10 || (o[0] == 172 && o[1] >= 16 && o[1] <= 31) || (o[0] == 192 && o[1] == 168);
	}

}
