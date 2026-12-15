import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

public class Prog03Test {
    public static void main(String[] args) throws Exception {
        Path tmp = Files.createTempFile("prog03_", ".txt");
        try {
            List<String> content = Arrays.asList(
                "INFO: inicio",
                "ERROR: fallo 1",
                "WARN: aviso",
                "ERROR: fallo 2",
                "INFO: fin"
            );
            Files.write(tmp, content, StandardCharsets.UTF_8);
            List<String> res = Solucion.filtrarLineas(tmp, "ERROR:");
            List<String> expected = Arrays.asList("ERROR: fallo 1", "ERROR: fallo 2");
            if (!expected.equals(res)) {
                throw new AssertionError("Expected " + expected + " but got " + res);
            }
            System.out.println("PASS Prog03Test");
        } finally {
            Files.deleteIfExists(tmp);
        }
    }
}
