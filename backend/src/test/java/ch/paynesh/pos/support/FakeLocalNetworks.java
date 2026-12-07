package ch.paynesh.pos.support;

import java.util.List;

import ch.paynesh.pos.printing.LocalNetworks;

/**
 * The server's own networks as set by the test; none by default, so tests never depend on the machine they run on.
 */
public class FakeLocalNetworks extends LocalNetworks {

	private volatile List<String> networks = List.of();

	public void set(List<String> networks) {
		this.networks = List.copyOf(networks);
	}

	@Override
	public List<String> networks() {
		return networks;
	}

	public void reset() {
		networks = List.of();
	}

}
