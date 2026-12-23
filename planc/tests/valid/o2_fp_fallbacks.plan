int g_cnt = 10;
double g_scale = 2.5;

class Pair : Object {
    public int a;
    public double w;
    public Pair (int a, double w) {
        this.a = a;
        this.w = w;
    }
    public double score (double x) {
        return this.w * x + (double) this.a;
    }
}

double bump_fp (double x) {
    return x * 2.0 + 1.0;
}

double live_across_call (double a, double b) {
    double keep = a * 1.5 + b;
    double t = bump_fp (b);
    return keep + t;
}

double dot_fma (double[] a, double[] b) {
    double acc = 0.0;
    for (int i = 0; i < a.length && i < b.length; i++) {
        acc += a[i] * b[i];
    }
    return acc;
}

float f32_ops (float x, int n) {
    float y = x * 2.0f + (float) n;
    return -y / 2.0f;
}

int test_ctrl (int[] arr, int idx, Pair? opt) {
    if (idx < 0 || idx >= arr.length) return -1;
    int v = arr[idx];
    int s = 0;
    int k = 0;
    do {
        s += k;
        k++;
    } while (k < 4);
    Pair q = opt ?? new Pair (7, 1.5);
    double sc = q.score (2.0);
    return v + s + (int) sc;
}

void main () {
    g_cnt += 5;
    g_scale = g_scale * 2.0;

    var da = new double[3];
    var db = new double[3];
    da[0] = 1.5; da[1] = 2.0; da[2] = -0.5;
    db[0] = 4.0; db[1] = 3.0; db[2] = 2.0;
    double df = dot_fma (da, db);

    double lac = live_across_call (2.0, 3.0);
    float f32 = f32_ops (1.5f, 5);
    double tern = (df > 5.0) ? 10.5 : -1.5;

    double z = 0.0;
    double nan = z / z;
    int nan_lt = (nan < 1.0) ? 1 : 0;
    int nan_nlt = !(nan < 1.0) ? 1 : 0;
    int nan_ge = (nan >= 1.0) ? 1 : 0;

    var ia = new int[2];
    ia[0] = 11; ia[1] = 22;
    int c1 = test_ctrl (ia, 1, null);
    int c2 = test_ctrl (ia, 5, null);
    ia.resize (4);
    ia[3] = 33;

    print (@"g=$g_cnt gs=$g_scale df=$df lac=$lac f32=$f32 tern=$tern\n");
    print (@"nan=$nan_lt,$nan_nlt,$nan_ge c=$c1,$c2 r=$(ia[3])\n");
}
