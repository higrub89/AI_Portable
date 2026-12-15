import java.util.*;

public class Prog02Test {
    public static void main(String[] args) {
        if (Math.abs(Solucion.mediaNotasValidas(null) - 0.0) > 1e-6) throw new AssertionError("null list");
        if (Math.abs(Solucion.mediaNotasValidas(Collections.emptyList()) - 0.0) > 1e-6) throw new AssertionError("empty");

        List<String> lines = Arrays.asList(
            null,
            "",
            "   ",
            "SinSeparador",
            ";7.0",
            "Ana;8.5",
            "Luis;6.5",
            "Pedro;11.0",
            "Maria;-1.0",
            "Juan;abc",
            "Extra;5.0;sobren",
            "NaN;NaN",
            "Inf;Infinity",
            "Eva;10.0"
        );
        double avg = Solucion.mediaNotasValidas(lines);
        double expected = (8.5 + 6.5 + 10.0) / 3.0;
        if (Math.abs(avg - expected) > 1e-6) {
            throw new AssertionError("Expected " + expected + " but got " + avg);
        }
        System.out.println("PASS Prog02Test");
    }
}
