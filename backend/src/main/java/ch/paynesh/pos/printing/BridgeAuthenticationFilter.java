package ch.paynesh.pos.printing;

import java.io.IOException;
import java.util.List;

import org.springframework.http.HttpHeaders;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.filter.OncePerRequestFilter;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

/**
 * Resolves {@code Authorization: Bridge <token>} to a {@link BridgePrincipal} with role BRIDGE, which may only call
 * {@code /bridge/**} (change add-escpos-printers, design D4). Not a bean, so it runs only in the security chain.
 */
public class BridgeAuthenticationFilter extends OncePerRequestFilter {

	public static final String ROLE = "BRIDGE";

	private static final String PREFIX = "Bridge ";

	private final BridgeTokens tokens;

	public BridgeAuthenticationFilter(BridgeTokens tokens) {
		this.tokens = tokens;
	}

	@Override
	protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
			throws ServletException, IOException {
		String header = request.getHeader(HttpHeaders.AUTHORIZATION);
		if (header != null && header.startsWith(PREFIX)) {
			tokens.printerFor(header.substring(PREFIX.length())).ifPresent(printer -> {
				var authentication = new UsernamePasswordAuthenticationToken(new BridgePrincipal(printer.id()), null,
						List.of(new SimpleGrantedAuthority("ROLE_" + ROLE)));
				SecurityContextHolder.getContext().setAuthentication(authentication);
			});
		}
		chain.doFilter(request, response);
	}

}
