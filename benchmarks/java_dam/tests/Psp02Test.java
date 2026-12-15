import java.util.*;

public class Psp02Test {
    public static void main(String[] args) throws Exception {
        if (Solucion.sumarEnParalelo(null, 2) != 0) throw new AssertionError("null list");
        if (Solucion.sumarEnParalelo(Collections.emptyList(), 2) != 0) throw new AssertionError("empty list");

        List<Integer> nums = Arrays.asList(1, 2, null, 3, 4, -5);
        int res = Solucion.sumarEnParalelo(nums, 3);
        int expected = 1 + 4 + 9 + 16 + 25;
        if (res != expected) {
            throw new AssertionError("Expected " + expected + " but got " + res);
        }
        System.out.println("PASS Psp02Test");
    }
}
