// Pure-Vala SPIR-V fragment shader for GSK textured/tinted quads (`planc --target=spirv`).
// Uses uniform_p0() as opacity and uniform_p1() as edge-softness/tint factor.

void main () {
    float x = frag_coord_x ();
    float y = frag_coord_y ();
    float w = uniform_width ();
    float h = uniform_height ();
    float u = clamp (x / w, 0.0, 1.0);
    float v = clamp (y / h, 0.0, 1.0);
    float alpha = clamp (uniform_p0 (), 0.0, 1.0);
    float tint = clamp (uniform_p1 (), 0.0, 1.0);
    float r = mix (0.094, 0.22, u) * tint;
    float g = mix (0.125, 0.59, v) * tint;
    float b = mix (0.157, 0.94, 0.5 * (u + v)) * tint;
    frag_color (r, g, b, alpha);
}
