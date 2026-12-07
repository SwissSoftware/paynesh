package ch.paynesh.pos.printing;

import java.util.ArrayList;
import java.util.List;

/**
 * A rendered ticket: rows of text, each printed large (double width and height) or normal, and image rows that print
 * the company logo. Stored in {@code print_job.content} as one row per line, large rows prefixed with "# ", normal
 * rows with two spaces, and image rows as "@ " plus the logo reference (change add-business-logo, design D6), so a
 * reprint prints exactly the same and the stored text is readable.
 */
public record Ticket(List<Row> rows) {

	/** A text row, or an image row when {@code imageRef} is set (then {@code text} is empty). */
	public record Row(boolean large, String text, String imageRef) {

		public Row(boolean large, String text) {
			this(large, text, null);
		}

		/** A row that prints the logo with this reference. */
		public static Row image(String imageRef) {
			return new Row(false, "", imageRef);
		}

		public boolean isImage() {
			return imageRef != null;
		}

	}

	private static final String IMAGE_PREFIX = "@ ";

	public static Ticket decode(String content) {
		List<Row> rows = new ArrayList<>();
		for (String line : content.split("\n", -1)) {
			if (line.startsWith(IMAGE_PREFIX)) {
				rows.add(Row.image(line.substring(IMAGE_PREFIX.length())));
			}
			else {
				rows.add(new Row(line.startsWith("# "), line.length() >= 2 ? line.substring(2) : ""));
			}
		}
		return new Ticket(rows);
	}

	public String encode() {
		var sb = new StringBuilder();
		for (Row row : rows) {
			if (!sb.isEmpty()) {
				sb.append('\n');
			}
			if (row.isImage()) {
				sb.append(IMAGE_PREFIX).append(row.imageRef());
			}
			else {
				sb.append(row.large() ? "# " : "  ").append(row.text());
			}
		}
		return sb.toString();
	}

	/** The same ticket with a REPRINT banner on top, so it is not mistaken for a new order. */
	public Ticket asReprint() {
		List<Row> marked = new ArrayList<>();
		marked.add(new Row(true, "*** REPRINT ***"));
		marked.addAll(rows);
		return new Ticket(marked);
	}

	/** The ticket with its running number on top, e.g. "BAR 0142" (design D3). */
	public Ticket numbered(String printerName, int ticketNo) {
		List<Row> numbered = new ArrayList<>();
		numbered.add(new Row(true, label(printerName, ticketNo)));
		numbered.addAll(rows);
		return new Ticket(numbered);
	}

	/** The ticket with its number row replaced, for a ticket moved to another printer (redirect-open-tickets, D4). */
	public Ticket relabeled(String printerName, int ticketNo) {
		List<Row> relabeled = new ArrayList<>(rows);
		relabeled.set(0, new Row(true, label(printerName, ticketNo)));
		return new Ticket(relabeled);
	}

	public static String label(String printerName, int ticketNo) {
		return printerName.toUpperCase() + " " + String.format("%04d", ticketNo);
	}

	/** A ticket for 80 mm paper. */
	public static Builder builder() {
		return new Builder(Printer.PaperWidth.MM80);
	}

	/** A ticket whose separators fit {@code paper} (change add-escpos-printers, design D2). */
	public static Builder builder(Printer.PaperWidth paper) {
		return new Builder(paper);
	}

	public static final class Builder {

		private final List<Row> rows = new ArrayList<>();

		private final int columns;

		private Builder(Printer.PaperWidth paper) {
			this.columns = paper.columns();
		}

		/** Characters per row at normal size. */
		public int columns() {
			return columns;
		}

		public Builder large(String text) {
			rows.add(new Row(true, text));
			return this;
		}

		public Builder normal(String text) {
			rows.add(new Row(false, text));
			return this;
		}

		/** A logo row (design D6). */
		public Builder image(String imageRef) {
			rows.add(Row.image(imageRef));
			return this;
		}

		public Builder separator() {
			return normal("-".repeat(columns));
		}

		public Ticket build() {
			return new Ticket(List.copyOf(rows));
		}

	}

}
