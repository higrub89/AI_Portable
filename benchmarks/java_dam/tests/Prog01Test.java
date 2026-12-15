import java.util.*;

public class Prog01Test {
    public static void main(String[] args) {
        if (!Solucion.topProductos(null, 5).isEmpty()) throw new AssertionError("null map");
        if (!Solucion.topProductos(Collections.emptyMap(), 1).isEmpty()) throw new AssertionError("empty map");

        Map<String, Integer> stock = new LinkedHashMap<>();
        stock.put("Teclado", 10);
        stock.put("Raton", 10);
        stock.put("Monitor", 25);
        stock.put("Cable", 2);
        stock.put("Webcam", null);

        List<String> res = Solucion.topProductos(stock, 5);
        List<String> expected = Arrays.asList("Monitor", "Raton", "Teclado");
        if (!expected.equals(res)) {
            throw new AssertionError("Expected " + expected + " but got " + res);
        }
        System.out.println("PASS Prog01Test");
    }
}
