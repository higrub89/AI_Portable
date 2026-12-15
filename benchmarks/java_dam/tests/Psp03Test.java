public class Psp03Test {
    public static void main(String[] args) throws Exception {
        String res = Solucion.enviarEcoLocal("Hola PSP DAM");
        if (!"ECO:Hola PSP DAM".equals(res)) {
            throw new AssertionError("Expected 'ECO:Hola PSP DAM' but got '" + res + "'");
        }
        System.out.println("PASS Psp03Test");
    }
}
