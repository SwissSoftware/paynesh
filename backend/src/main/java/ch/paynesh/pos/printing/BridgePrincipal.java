package ch.paynesh.pos.printing;

/** A print bridge, authenticated for exactly one USB printer (change add-escpos-printers, design D4). */
public record BridgePrincipal(long printerId) {
}
