package ch.paynesh.pos.printing;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.HexFormat;
import java.util.Optional;

import org.springframework.stereotype.Component;

/**
 * Print bridge credentials (change add-escpos-printers, design D4): a random 32-byte token per paired USB printer,
 * given to the device once; the server keeps only its SHA-256.
 */
@Component
public class BridgeTokens {

	private static final SecureRandom RANDOM = new SecureRandom();

	private final PrinterRepository printers;

	public BridgeTokens(PrinterRepository printers) {
		this.printers = printers;
	}

	/** A new token, URL-safe base64 without padding. */
	static String generate() {
		byte[] bytes = new byte[32];
		RANDOM.nextBytes(bytes);
		return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
	}

	static String hash(String token) {
		try {
			return HexFormat.of()
				.formatHex(MessageDigest.getInstance("SHA-256").digest(token.getBytes(StandardCharsets.UTF_8)));
		}
		catch (NoSuchAlgorithmException ex) {
			throw new IllegalStateException(ex);
		}
	}

	/** The USB printer paired with {@code token}; empty for unknown, replaced, or deleted ones. */
	public Optional<Printer> printerFor(String token) {
		if (token == null || token.isBlank() || token.length() > 100) {
			return Optional.empty();
		}
		return printers.findByBridgeTokenHash(hash(token.trim()));
	}

}
