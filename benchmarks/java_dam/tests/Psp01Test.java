public class Psp01Test {
    public static void main(String[] args) throws Exception {
        if (Solucion.contarConcurrente(0, 100) != 0) throw new AssertionError("0 hilos");
        if (Solucion.contarConcurrente(4, 0) != 0) throw new AssertionError("0 inc");
        int total = Solucion.contarConcurrente(8, 25000);
        if (total != 200000) {
            throw new AssertionError("Race condition or wrong sum: expected 200000, got " + total);
        }
        System.out.println("PASS Psp01Test");
    }
}
