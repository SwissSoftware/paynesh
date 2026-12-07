package ch.paynesh.pos.printing;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.Optional;

import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class PrintJobRepository {

	private static final String SELECT = """
			SELECT j.id, j.order_id, j.invoice_id, j.printer_id, coalesce(p.name, j.printer_name) AS printer_name, j.kind,
			       j.content,
			       j.status, j.attempts, j.waiting_reason, j.last_error, j.first_attempt_at, j.next_attempt_at, j.reprint_of,
			       j.ticket_no, j.line_count, j.resolution, j.resolved_at, j.created_at,
			       EXISTS (SELECT 1 FROM print_job r WHERE r.reprint_of = j.id) AS reprinted
			FROM print_job j LEFT JOIN printer p ON p.id = j.printer_id""";

	private final JdbcClient jdbc;

	public PrintJobRepository(JdbcClient jdbc) {
		this.jdbc = jdbc;
	}

	/** Exactly one of {@code orderId} and {@code invoiceId} is set. */
	public long insertPending(Long orderId, Long invoiceId, long printerId, PrintJob.Kind kind, String content,
			Long reprintOf, int ticketNo, int lineCount, Instant now) {
		return jdbc.sql("""
				INSERT INTO print_job (order_id, invoice_id, printer_id, printer_name, kind, content, reprint_of,
				                       ticket_no, line_count, created_at)
				VALUES (?, ?, ?, (SELECT name FROM printer WHERE id = ?), ?, ?, ?, ?, ?, ?) RETURNING id""")
			.params(orderId, invoiceId, printerId, printerId, kind.dbValue(), content, reprintOf, ticketNo,
					lineCount, Timestamp.from(now))
			.query(Long.class)
			.single();
	}

	/**
	 * A ticket that cannot be delivered without a configuration change, e.g. because its printer is inactive.
	 * {@code printerId} is the printer it was meant for; null only for jobs whose printer is unknown.
	 */
	public long insertFailed(Long orderId, Long invoiceId, Long printerId, PrintJob.Kind kind, String content,
			Long reprintOf, int lineCount, String error, Instant now) {
		return jdbc.sql("""
				INSERT INTO print_job (order_id, invoice_id, printer_id, printer_name, kind, content, reprint_of,
				                       line_count, status, last_error, created_at)
				VALUES (?, ?, ?, (SELECT name FROM printer WHERE id = ?), ?, ?, ?, ?, 'failed', ?, ?) RETURNING id""")
			.params(orderId, invoiceId, printerId, printerId, kind.dbValue(), content, reprintOf, lineCount, error,
					Timestamp.from(now))
			.query(Long.class)
			.single();
	}

	public Optional<PrintJob> find(long id) {
		return jdbc.sql(SELECT + " WHERE j.id = ?").param(id).query(this::map).optional();
	}

	/** Locks the job row until the transaction ends, so two resolutions of one ticket are serialised. */
	public Optional<PrintJob> findForUpdate(long id) {
		return jdbc.sql(SELECT + " WHERE j.id = ? FOR UPDATE OF j").param(id).query(this::map).optional();
	}

	public List<PrintJob> findByInvoice(long invoiceId) {
		return jdbc.sql(SELECT + " WHERE j.invoice_id = ? ORDER BY j.id").param(invoiceId).query(this::map).list();
	}

	public List<PrintJob> findByOrder(long orderId) {
		return jdbc.sql(SELECT + " WHERE j.order_id = ? ORDER BY j.id").param(orderId).query(this::map).list();
	}

	/**
	 * Active network printers that have a pending job whose turn has come (change redirect-open-tickets, design D1).
	 * USB printers are left out: their print bridge takes the jobs (change add-escpos-printers, design D1).
	 */
	public List<Long> findPrintersWithDueJobs(Instant now) {
		return jdbc.sql("""
				SELECT DISTINCT j.printer_id FROM print_job j
				JOIN printer p ON p.id = j.printer_id AND p.active AND p.connection <> 'usb'
				WHERE j.status = 'pending' AND (j.next_attempt_at IS NULL OR j.next_attempt_at <= ?)""")
			.param(Timestamp.from(now))
			.query(Long.class)
			.list();
	}

	/**
	 * The printer's open tickets (change redirect-open-tickets, design D2): {@code pending} waiting, {@code printing}
	 * being sent right now, {@code unclear} unclear and not resolved.
	 */
	public record OpenTickets(int pending, int printing, int unclear) {

		public boolean any() {
			return pending + printing + unclear > 0;
		}

	}

	public OpenTickets countOpen(long printerId) {
		return jdbc.sql("""
				SELECT count(*) FILTER (WHERE status = 'pending') AS pending,
				       count(*) FILTER (WHERE status = 'printing') AS printing,
				       count(*) FILTER (WHERE status = 'unclear' AND resolution IS NULL) AS unclear
				FROM print_job WHERE printer_id = ?""")
			.param(printerId)
			.query((rs, row) -> new OpenTickets(rs.getInt("pending"), rs.getInt("printing"), rs.getInt("unclear")))
			.single();
	}

	/** The printer's pending jobs, oldest first, locked until the transaction ends. */
	public List<PrintJob> findPendingForUpdate(long printerId) {
		return jdbc.sql(SELECT + " WHERE j.printer_id = ? AND j.status = 'pending' ORDER BY j.id FOR UPDATE OF j")
			.param(printerId)
			.query(this::map)
			.list();
	}

	/** The printer's unclear jobs that are not resolved, oldest first, locked until the transaction ends. */
	public List<PrintJob> findUnresolvedForUpdate(long printerId) {
		return jdbc.sql(SELECT + " WHERE j.printer_id = ? AND j.status = 'unclear' AND j.resolution IS NULL"
				+ " ORDER BY j.id FOR UPDATE OF j")
			.param(printerId)
			.query(this::map)
			.list();
	}

	/**
	 * Moves a job that is still pending on {@code from} to {@code to}, with its new content and number, and as if it
	 * had never been tried (design D4). Returns whether it moved the job.
	 */
	public boolean redirectPending(long id, long from, long to, String content, Integer ticketNo) {
		return jdbc.sql("""
				UPDATE print_job SET printer_id = ?, printer_name = (SELECT name FROM printer WHERE id = ?), content = ?,
				                     ticket_no = ?, attempts = 0, first_attempt_at = NULL, next_attempt_at = NULL,
				                     waiting_reason = NULL, last_error = NULL
				WHERE id = ? AND status = 'pending' AND printer_id = ?""")
			.params(to, to, content, ticketNo, id, from)
			.update() == 1;
	}

	/** Moves an unresolved unclear job to {@code to} unchanged, so the target's stations list it (design D4). */
	public boolean moveUnclear(long id, long from, long to) {
		return jdbc.sql("""
				UPDATE print_job SET printer_id = ?, printer_name = (SELECT name FROM printer WHERE id = ?)
				WHERE id = ? AND status = 'unclear' AND resolution IS NULL AND printer_id = ?""")
			.params(to, to, id, from)
			.update() == 1;
	}

	/** Fails every pending job of the printer (design D6). Returns how many. */
	public int failAllPending(long printerId, String error) {
		return jdbc.sql("""
				UPDATE print_job SET status = 'failed', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				WHERE status = 'pending' AND printer_id = ?""")
			.params(error, printerId)
			.update();
	}

	/** Whether the printer has a job waiting or being printed. */
	public boolean hasJobsInProgress(long printerId) {
		return jdbc.sql("SELECT EXISTS (SELECT 1 FROM print_job WHERE printer_id = ? AND status IN ('pending', 'printing'))")
			.param(printerId)
			.query(Boolean.class)
			.single();
	}

	/** The oldest pending job of a printer. Later jobs wait for it, so tickets print in order. */
	public Optional<PrintJob> findNextPending(long printerId) {
		return jdbc.sql(SELECT + " WHERE j.printer_id = ? AND j.status = 'pending' ORDER BY j.id LIMIT 1")
			.param(printerId)
			.query(this::map)
			.optional();
	}

	/**
	 * Marks the job as being printed and counts the attempt, committed before the ticket goes to the printer, so a
	 * crash in between is detected at startup (design D2). The retry pauses run from the first attempt. Takes the job
	 * only while it is still pending on {@code printerId}, so a job redirected or discarded meanwhile is not sent to
	 * the old printer (change redirect-open-tickets, design D4). Returns whether it took the job.
	 */
	public boolean startAttempt(long id, long printerId, Instant now) {
		return jdbc.sql("""
				UPDATE print_job SET status = 'printing', attempts = attempts + 1,
				                     first_attempt_at = coalesce(first_attempt_at, ?)
				WHERE id = ? AND status = 'pending' AND printer_id = ?""")
			.params(Timestamp.from(now), id, printerId)
			.update() == 1;
	}

	public void markPrinted(long id, Instant now) {
		jdbc.sql("""
				UPDATE print_job SET status = 'printed', printed_at = ?, waiting_reason = NULL, last_error = NULL,
				                     next_attempt_at = NULL
				WHERE id = ?""")
			.params(Timestamp.from(now), id)
			.update();
	}

	/** Nothing was printed: the job waits for its next attempt and keeps its place in the queue (design D1). */
	public void waitFor(long id, String reason, Instant next) {
		jdbc.sql("UPDATE print_job SET status = 'pending', waiting_reason = ?, next_attempt_at = ? WHERE id = ?")
			.params(reason, Timestamp.from(next), id)
			.update();
	}

	/** The printer may have printed the ticket; it is never sent again automatically. */
	public void markUnclear(long id, String error) {
		jdbc.sql("""
				UPDATE print_job SET status = 'unclear', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				WHERE id = ?""")
			.params(error, id)
			.update();
	}

	public void markFailed(long id, String error) {
		jdbc.sql("""
				UPDATE print_job SET status = 'failed', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				WHERE id = ?""")
			.params(error, id)
			.update();
	}

	/**
	 * Records how an unclear ticket was resolved (design D5). "printed" also sets the ticket to printed; "reprint"
	 * leaves it unclear, because the reprint replaces it. {@code stationId} is null when a waiter or admin reprinted.
	 */
	public void resolve(long id, PrintJob.Resolution resolution, Long stationId, Instant now) {
		jdbc.sql("""
				UPDATE print_job SET resolution = ?, resolved_at = ?, resolved_by_station = ?,
				                     status = CASE WHEN ? = 'printed' THEN 'printed' ELSE status END,
				                     printed_at = CASE WHEN ? = 'printed' THEN ? ELSE printed_at END
				WHERE id = ?""")
			.params(resolution.dbValue(), Timestamp.from(now), stationId, resolution.dbValue(), resolution.dbValue(),
					Timestamp.from(now), id)
			.update();
	}

	/**
	 * Fails a job that is still pending on {@code printerId}; a job taken by the worker or moved meanwhile is left
	 * alone. Returns whether it failed the job.
	 */
	public boolean failPending(long id, long printerId, String error) {
		return jdbc.sql("""
				UPDATE print_job SET status = 'failed', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				WHERE id = ? AND status = 'pending' AND printer_id = ?""")
			.params(error, id, printerId)
			.update() == 1;
	}

	/**
	 * Pending jobs of inactive printers fail: they would never be printed (change redirect-open-tickets, design D1).
	 * Returns how many.
	 */
	public int failPendingOfInactivePrinters(String error) {
		return jdbc.sql("""
				UPDATE print_job j SET status = 'failed', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				FROM printer p
				WHERE p.id = j.printer_id AND NOT p.active AND j.status = 'pending'""")
			.param(error)
			.update();
	}

	/** Jobs left in {@code printing} by a stopped process become unclear (design D2). Returns how many. */
	public int markInterruptedUnclear(String error) {
		return jdbc.sql("""
				UPDATE print_job SET status = 'unclear', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				WHERE status = 'printing'""")
			.param(error)
			.update();
	}

	/**
	 * Like {@link #markInterruptedUnclear(String)}, but leaves jobs a print bridge took after {@code claimedAfter}: the
	 * bridge may still report them, so a server restart does not make them unclear (change add-escpos-printers,
	 * design D5). Older claims are left to {@link #markExpiredClaimsUnclear}.
	 */
	public int markInterruptedUnclear(String error, Instant claimedAfter) {
		return jdbc.sql("""
				UPDATE print_job SET status = 'unclear', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				WHERE status = 'printing' AND (claimed_at IS NULL OR claimed_at <= ?)""")
			.params(error, Timestamp.from(claimedAfter))
			.update();
	}

	// --- print bridge (change add-escpos-printers, design D5)

	/**
	 * Takes the job for a print bridge: like {@link #startAttempt}, and records when, so a bridge that never reports
	 * back is noticed. Returns whether it took the job.
	 */
	public boolean claim(long id, long printerId, Instant now) {
		return jdbc.sql("""
				UPDATE print_job SET status = 'printing', attempts = attempts + 1,
				                     first_attempt_at = coalesce(first_attempt_at, ?), claimed_at = ?
				WHERE id = ? AND status = 'pending' AND printer_id = ?""")
			.params(Timestamp.from(now), Timestamp.from(now), id, printerId)
			.update() == 1;
	}

	/** The printer's job a bridge took and has not reported yet, if any. */
	public Optional<PrintJob> findClaimed(long printerId) {
		return jdbc.sql(SELECT + " WHERE j.printer_id = ? AND j.status = 'printing' ORDER BY j.id LIMIT 1")
			.param(printerId)
			.query(this::map)
			.optional();
	}

	/** How many of the printer's jobs wait or are being printed. */
	public int countWaiting(long printerId) {
		return jdbc.sql("SELECT count(*) FROM print_job WHERE printer_id = ? AND status IN ('pending', 'printing')")
			.param(printerId)
			.query(Integer.class)
			.single();
	}

	/** USB printer jobs a bridge took before {@code claimedBefore} and never reported become unclear. */
	public int markExpiredClaimsUnclear(String error, Instant claimedBefore) {
		return jdbc.sql("""
				UPDATE print_job j SET status = 'unclear', last_error = ?, waiting_reason = NULL, next_attempt_at = NULL
				FROM printer p
				WHERE p.id = j.printer_id AND p.connection = 'usb' AND j.status = 'printing' AND j.claimed_at < ?""")
			.params(error, Timestamp.from(claimedBefore))
			.update();
	}

	private PrintJob map(ResultSet rs, int row) throws SQLException {
		long printerId = rs.getLong("printer_id");
		Long printer = rs.wasNull() ? null : printerId;
		long reprintOf = rs.getLong("reprint_of");
		Long original = rs.wasNull() ? null : reprintOf;
		int ticketNo = rs.getInt("ticket_no");
		Integer number = rs.wasNull() ? null : ticketNo;
		return new PrintJob(rs.getLong("id"), rs.getObject("order_id", Long.class),
				rs.getObject("invoice_id", Long.class), printer, rs.getString("printer_name"), PrintJob.Kind.fromDb(rs.getString("kind")),
				rs.getString("content"), PrintJob.Status.fromDb(rs.getString("status")), rs.getInt("attempts"),
				rs.getString("waiting_reason"), rs.getString("last_error"), instant(rs, "first_attempt_at"),
				instant(rs, "next_attempt_at"), original, rs.getBoolean("reprinted"), number, rs.getInt("line_count"),
				PrintJob.Resolution.fromDb(rs.getString("resolution")), instant(rs, "resolved_at"),
				instant(rs, "created_at"));
	}

	private static Instant instant(ResultSet rs, String column) throws SQLException {
		Timestamp t = rs.getTimestamp(column);
		return t == null ? null : t.toInstant();
	}

}
