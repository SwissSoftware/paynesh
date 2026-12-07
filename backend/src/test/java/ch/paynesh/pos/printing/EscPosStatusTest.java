package ch.paynesh.pos.printing;

import static org.assertj.core.api.Assertions.assertThat;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;

import org.junit.jupiter.api.Test;

import com.fasterxml.jackson.databind.ObjectMapper;

/** The status table of design D3, against the vectors shared with the app's print bridge (design D6). */
class EscPosStatusTest {

	@Test
	@SuppressWarnings("unchecked")
	void sharedVectors() throws Exception {
		Map<String, Object> file = new ObjectMapper()
			.readValue(Files.readString(Path.of("../testdata/escpos_status_vectors.json")), Map.class);
		List<Map<String, Object>> vectors = (List<Map<String, Object>>) file.get("vectors");
		assertThat(vectors).hasSizeGreaterThan(5);
		for (Map<String, Object> v : vectors) {
			assertThat(EscPosStatus.interpret((Integer) v.get("n1"), (Integer) v.get("n2"), (Integer) v.get("n4")))
				.as((String) v.get("name"))
				.isEqualTo(PrinterState.valueOf((String) v.get("state")));
		}
	}

}
