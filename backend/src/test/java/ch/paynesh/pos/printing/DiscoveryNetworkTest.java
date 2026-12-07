package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.util.List;
import java.util.function.Supplier;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.ValueSource;

import ch.paynesh.pos.common.ApiException;
import ch.paynesh.pos.printing.DiscoveryNetwork.Target;

/**
 * What the printer search covers (add-printer-discovery, design D3; improve-printer-discovery, design D3, D4).
 */
class DiscoveryNetworkTest {

	/** The server's own networks must not matter unless the admin's device is the server. */
	private static final Supplier<List<String>> NOT_ASKED = () -> {
		throw new AssertionError("the server's networks were asked");
	};

	private static Target resolve(String given, String forwardedFor, String remoteAddress) {
		return DiscoveryNetwork.resolve(given, forwardedFor, remoteAddress, NOT_ASKED);
	}

	@ParameterizedTest
	@CsvSource({ "192.168.1.23, 192.168.1", "10.0.5.7, 10.0.5", "172.20.1.9, 172.20.1", "172.31.0.1, 172.31.0" })
	void usesTheNetworkOfTheAdminsDevice(String client, String network) {
		assertThat(resolve(null, client, "172.18.0.5")).isEqualTo(new Target.Network(network));
		assertThat(resolve("", null, client)).isEqualTo(new Target.Network(network));
	}

	@ParameterizedTest
	@ValueSource(strings = { "8.8.8.8", "172.32.0.1", "192.169.1.1", "300.1.1.1", "fe80::1" })
	void anUnknownDeviceNetworkAsksForTheNetwork(String client) {
		assertThatThrownBy(() -> resolve(null, null, client)).isInstanceOfSatisfying(ApiException.class,
				e -> assertThat(e.fieldErrors().get("network")).isEqualTo(DiscoveryNetwork.UNKNOWN));
	}

	@ParameterizedTest
	@ValueSource(strings = { "8.8.8", "192.168.1.0/24", "300.1.1", "abc", "172.15.0", "8.8.8.8", "192.168.1.256",
			"10.0.0.1.5" })
	void anEnteredNetworkOrAddressMustBePrivate(String given) {
		assertThatThrownBy(() -> resolve(given, "192.168.1.23", null)).isInstanceOfSatisfying(ApiException.class,
				e -> assertThat(e.fieldErrors().get("network")).isEqualTo(DiscoveryNetwork.INVALID)
					.contains("private network"));
	}

	@ParameterizedTest
	@CsvSource({ "192.168.1, 192.168.1", "' 10.0.5 ', 10.0.5", "172.16.0, 172.16.0" })
	void anEnteredNetworkWins(String given, String network) {
		assertThat(resolve(given, "192.168.7.7", "192.168.7.7")).isEqualTo(new Target.Network(network));
	}

	@ParameterizedTest
	@CsvSource({ "192.168.1.107, 192.168.1.107", "' 10.0.5.20 ', 10.0.5.20" })
	void anEnteredAddressIsCheckedAlone(String given, String address) {
		assertThat(resolve(given, null, "127.0.0.1")).isEqualTo(new Target.Single(address));
	}

	@ParameterizedTest
	@CsvSource({ "'10.1.1.1, 192.168.1.23', 192.168.1" })
	void takesTheLastForwardedAddress(String header, String network) {
		assertThat(resolve(null, header, "172.18.0.5")).isEqualTo(new Target.Network(network));
	}

	@ParameterizedTest
	@ValueSource(strings = { "127.0.0.1", "0:0:0:0:0:0:0:1", "::1" })
	void onTheServerItselfTheServersNetworkIsSearched(String client) {
		assertThat(DiscoveryNetwork.resolve(null, null, client, () -> List.of("192.168.1")))
			.isEqualTo(new Target.Network("192.168.1"));
	}

	@Test
	void withSeveralServerNetworksTheAdminChooses() {
		assertThatThrownBy(() -> DiscoveryNetwork.resolve(null, null, "127.0.0.1", () -> List.of("192.168.1", "10.0.5")))
			.isInstanceOfSatisfying(ApiException.class, e -> {
				assertThat(e.fieldErrors().get("network"))
					.isEqualTo("Enter the network to search, e.g. 192.168.1 or 10.0.5");
				assertThat(e.properties()).containsEntry("networks", List.of("192.168.1", "10.0.5"));
			});
	}

	@Test
	void withoutServerNetworkTheAdminIsAsked() {
		assertThatThrownBy(() -> DiscoveryNetwork.resolve(null, null, "127.0.0.1", List::of))
			.isInstanceOfSatisfying(ApiException.class,
					e -> assertThat(e.fieldErrors().get("network")).isEqualTo(DiscoveryNetwork.UNKNOWN));
	}

}
