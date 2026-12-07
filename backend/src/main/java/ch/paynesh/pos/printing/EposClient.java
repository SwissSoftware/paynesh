package ch.paynesh.pos.printing;

import java.io.IOException;
import java.io.StringReader;
import java.net.ConnectException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpConnectTimeoutException;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.nio.channels.UnresolvedAddressException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Base64;
import java.util.Map;
import java.util.Optional;
import java.util.function.Function;

import javax.xml.XMLConstants;
import javax.xml.parsers.DocumentBuilderFactory;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;
import org.xml.sax.InputSource;

import ch.paynesh.pos.settings.LogoStore;

/**
 * Sends a ticket to an Epson printer with ePOS-Print XML over HTTP (design D3): {@code POST
 * /cgi-bin/epos/service.cgi?devid=...&timeout=...} with a SOAP envelope, and reads {@code success} and {@code code}
 * from the answer.
 */
@Component
public class EposClient implements PrinterTransport {


	static final String OFFLINE = "printer offline";

	static final String NO_ANSWER = "no answer from printer; check the ticket and reprint if needed";

	static final String CHECK = "; check the ticket and reprint if needed";

	private static final Map<String, PrintResult> CODES = Map.ofEntries(
			// The printer did not start printing and recovers once staff fix it.
			Map.entry("EPTR_REC_EMPTY", new PrintResult.NotPrinted("paper end")),
			Map.entry("EPTR_COVER_OPEN", new PrintResult.NotPrinted("cover open")),
			// The printer may have printed part or all of the ticket.
			Map.entry("EPTR_CUTTER", new PrintResult.Unclear("cutter error" + CHECK)),
			Map.entry("EPTR_MECHANICAL", new PrintResult.Unclear("mechanical error" + CHECK)),
			Map.entry("EPTR_AUTOMATICAL", new PrintResult.Unclear("printer error (automatic recovery)" + CHECK)),
			Map.entry("EPTR_UNRECOVERABLE", new PrintResult.Unclear("printer error (unrecoverable)" + CHECK)),
			Map.entry("PrintSystemError", new PrintResult.Unclear("print system error" + CHECK)),
			Map.entry("EX_BADPORT", new PrintResult.Unclear("printer port error" + CHECK)),
			Map.entry("EX_TIMEOUT", new PrintResult.Unclear("printer timeout" + CHECK)),
			Map.entry("EX_SPOOLER", new PrintResult.Unclear("printer spooler error" + CHECK)),
			Map.entry("EX_ENPC_TIMEOUT", new PrintResult.Unclear("printer timeout" + CHECK)),
			// Rejected before printing because of the configuration or the data.
			Map.entry("DeviceNotFound", new PrintResult.Failed("device ID not found on the printer")),
			Map.entry("SchemaError", new PrintResult.Failed("invalid print data")));

	private final HttpClient http;

	private final Duration eposTimeout;

	private final Duration connectTimeout;

	private final LogoRasters rasters;

	@Autowired
	public EposClient(@Value("${pos.printing.connect-timeout:3s}") Duration connectTimeout,
			@Value("${pos.printing.epos-timeout:10s}") Duration eposTimeout, LogoRasters rasters) {
		this.http = httpClient(connectTimeout);
		this.eposTimeout = eposTimeout;
		this.connectTimeout = connectTimeout;
		this.rasters = rasters;
	}

	public EposClient(Duration connectTimeout, Duration eposTimeout, LogoStore logos) {
		this(connectTimeout, eposTimeout, new LogoRasters(logos));
	}

	/** An HTTP client that Epson's web server answers; shared with the printer search (add-printer-discovery). */
	static HttpClient httpClient(Duration connectTimeout) {
		return HttpClient.newBuilder()
			// The default HTTP_2 sends "Upgrade: h2c"; Epson's web server then closes the connection without answer.
			.version(HttpClient.Version.HTTP_1_1)
			.connectTimeout(connectTimeout)
			.followRedirects(HttpClient.Redirect.NEVER)
			.build();
	}

	/**
	 * Whether the printer accepts a connection, without printing anything (design D4, baseline). Used to watch idle
	 * printers.
	 */
	@Override
	public PrinterState status(Printer printer) {
		return reachable(printer) ? PrinterState.READY : PrinterState.OFFLINE;
	}

	public boolean reachable(Printer printer) {
		URI uri = uri(printer);
		int port = uri.getPort() != -1 ? uri.getPort() : "https".equals(uri.getScheme()) ? 443 : 80;
		try (var socket = new Socket()) {
			socket.connect(new InetSocketAddress(uri.getHost(), port), (int) connectTimeout.toMillis());
			return true;
		}
		catch (IOException | IllegalArgumentException ex) {
			return false;
		}
	}

	@Override
	public PrintResult print(Printer printer, Ticket ticket) {
		HttpRequest request = HttpRequest.newBuilder(uri(printer))
			// The printer answers within its own timeout; the margin covers the network.
			.timeout(eposTimeout.plus(eposTimeout.dividedBy(2)))
			.header("Content-Type", "text/xml; charset=utf-8")
			.header("SOAPAction", "\"\"")
			.POST(HttpRequest.BodyPublishers.ofString(envelope(ticket, ref -> rasters.raster(ref, printer.paperWidth())), StandardCharsets.UTF_8))
			.build();
		HttpResponse<String> response;
		try {
			response = http.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
		}
		catch (HttpConnectTimeoutException | ConnectException | UnresolvedAddressException ex) {
			return new PrintResult.NotPrinted(OFFLINE);
		}
		catch (HttpTimeoutException ex) {
			return new PrintResult.Unclear(NO_ANSWER);
		}
		catch (IOException ex) {
			// The connection broke after it was opened: the ticket may or may not have printed.
			return ex.getCause() instanceof ConnectException || ex.getCause() instanceof UnresolvedAddressException
					? new PrintResult.NotPrinted(OFFLINE) : new PrintResult.Unclear(NO_ANSWER);
		}
		catch (InterruptedException ex) {
			Thread.currentThread().interrupt();
			return new PrintResult.Unclear(NO_ANSWER);
		}
		if (response.statusCode() == 404) {
			return new PrintResult.Failed("ePOS-Print is not enabled on the printer");
		}
		if (response.statusCode() != 200) {
			return new PrintResult.Unclear("printer answered HTTP " + response.statusCode() + CHECK);
		}
		return parse(response.body());
	}

	static PrintResult parse(String body) {
		Element answer;
		try {
			var factory = DocumentBuilderFactory.newInstance();
			factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
			factory.setFeature(XMLConstants.FEATURE_SECURE_PROCESSING, true);
			factory.setNamespaceAware(true);
			NodeList found = factory.newDocumentBuilder()
				.parse(new InputSource(new StringReader(body)))
				.getElementsByTagNameNS("*", "response");
			answer = found.getLength() == 0 ? null : (Element) found.item(0);
		}
		catch (Exception ex) {
			answer = null;
		}
		if (answer == null) {
			return new PrintResult.Unclear(NO_ANSWER);
		}
		if ("true".equals(answer.getAttribute("success"))) {
			return new PrintResult.Printed();
		}
		String code = answer.getAttribute("code");
		return CODES.getOrDefault(code, new PrintResult.Unclear("printer error " + code + CHECK));
	}

	URI uri(Printer printer) {
		String base = printer.address().trim();
		if (!base.startsWith("http://") && !base.startsWith("https://")) {
			base = "http://" + base;
		}
		if (base.endsWith("/")) {
			base = base.substring(0, base.length() - 1);
		}
		return URI.create(base + "/cgi-bin/epos/service.cgi?devid="
				+ URLEncoder.encode(printer.deviceId(), StandardCharsets.UTF_8) + "&timeout=" + eposTimeout.toMillis());
	}

	/** An ePOS-Print document without content: the printer answers but prints nothing (no feed, no cut). */
	static final String EMPTY_DOCUMENT = """
			<?xml version="1.0" encoding="utf-8"?>
			<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>\
			<epos-print xmlns="http://www.epson-pos.com/schemas/2011/03/epos-print"></epos-print>\
			</s:Body></s:Envelope>""";

	/** The logo for 80 mm paper (design D6). */
	Optional<MonoRaster> raster(String ref) {
		return rasters.raster(ref, Printer.PaperWidth.MM80);
	}

	/** The ePOS-Print document of a ticket without image rows (they are skipped). */
	static String envelope(Ticket ticket) {
		return envelope(ticket, ref -> Optional.empty());
	}

	/**
	 * The ePOS-Print document: text rows, large rows in double width and height, image rows as a centered mono
	 * raster (skipped when {@code rasters} has none), then feed and cut.
	 */
	static String envelope(Ticket ticket, Function<String, Optional<MonoRaster>> rasters) {
		var sb = new StringBuilder("""
				<?xml version="1.0" encoding="utf-8"?>
				<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>\
				<epos-print xmlns="http://www.epson-pos.com/schemas/2011/03/epos-print">\
				<text lang="en" smooth="true"/>""");
		Boolean large = null;
		for (Ticket.Row row : ticket.rows()) {
			if (row.isImage()) {
				rasters.apply(row.imageRef()).ifPresent(r -> image(sb, r));
				continue;
			}
			if (large == null || large != row.large()) {
				large = row.large();
				sb.append("<text dw=\"").append(large).append("\" dh=\"").append(large).append("\"/>");
			}
			sb.append("<text>").append(escape(row.text())).append("&#10;</text>");
		}
		return sb.append("<feed line=\"3\"/><cut type=\"feed\"/></epos-print></s:Body></s:Envelope>").toString();
	}

	private static void image(StringBuilder sb, MonoRaster raster) {
		sb.append("<image width=\"")
			.append(raster.width())
			.append("\" height=\"")
			.append(raster.height())
			.append("\" color=\"color_1\" mode=\"mono\" align=\"center\">")
			.append(Base64.getEncoder().encodeToString(raster.data()))
			.append("</image>");
	}

	private static String escape(String s) {
		return s.replace("&", "&amp;")
			.replace("<", "&lt;")
			.replace(">", "&gt;")
			.replace("\"", "&quot;")
			.replace("'", "&apos;");
	}

}
