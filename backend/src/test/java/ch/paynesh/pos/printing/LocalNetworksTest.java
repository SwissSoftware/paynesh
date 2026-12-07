package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.List;

import org.junit.jupiter.api.Test;

import ch.paynesh.pos.printing.LocalNetworks.Candidate;

/** Which of the server's own networks the printer search may use (improve-printer-discovery, design D4). */
class LocalNetworksTest {

	private static Candidate lan(String name, int a, int b, int c, int d, int prefix) {
		return new Candidate(name, true, false, false, false, new byte[] { (byte) a, (byte) b, (byte) c, (byte) d },
				prefix);
	}

	@Test
	void keepsTheLanAndSkipsLoopbackVpnContainersAndPublicAddresses() {
		List<Candidate> interfaces = List.of(
				new Candidate("lo0", true, true, false, false, new byte[] { 127, 0, 0, 1 }, 8),
				lan("en0", 192, 168, 1, 104, 24),
				// A VPN like utun4 at 172.31.29.73 is point-to-point.
				new Candidate("utun4", true, false, false, true, new byte[] { (byte) 172, 31, 29, 73 }, 32),
				lan("docker0", 172, 17, 0, 1, 16), lan("br-1a2b3c", 172, 18, 0, 1, 16),
				lan("vmnet8", 192, 168, 50, 1, 24), lan("en5", 8, 8, 8, 8, 24),
				new Candidate("en1", false, false, false, false, new byte[] { 10, 0, 5, 4 }, 24),
				lan("en2", 10, 1, 2, 3, 8));

		assertThat(LocalNetworks.choose(interfaces)).containsExactly("192.168.1");
	}

	@Test
	void listsSeveralNetworksOnceEach() {
		assertThat(LocalNetworks.choose(List.of(lan("en0", 192, 168, 1, 104, 24), lan("en1", 10, 0, 5, 4, 24),
				lan("en2", 192, 168, 1, 105, 24))))
			.containsExactly("192.168.1", "10.0.5");
	}

	@Test
	void readsTheRealInterfacesWithoutFailing() {
		assertThat(new LocalNetworks().networks()).allSatisfy(n -> assertThat(n).matches("\\d+\\.\\d+\\.\\d+"));
	}

}
