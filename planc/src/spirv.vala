// Deterministic SPIR-V 1.0 Fragment Shader backend for planc (--target=spirv, GX-01/GX-02/GX-04).

namespace Planc {

    public sealed class SpirvBackend : Object {

        // SPIR-V 1.0 opcodes
        private const uint16 OP_CAPABILITY          = 17;
        private const uint16 OP_MEMORY_MODEL        = 14;
        private const uint16 OP_ENTRY_POINT         = 15;
        private const uint16 OP_EXECUTION_MODE      = 16;
        private const uint16 OP_DECORATE            = 71;
        private const uint16 OP_MEMBER_DECORATE     = 72;
        private const uint16 OP_TYPE_VOID           = 19;
        private const uint16 OP_TYPE_FLOAT          = 22;
        private const uint16 OP_TYPE_INT            = 21;
        private const uint16 OP_TYPE_VECTOR         = 23;
        private const uint16 OP_TYPE_POINTER        = 32;
        private const uint16 OP_TYPE_FUNCTION       = 33;
        private const uint16 OP_TYPE_STRUCT         = 30;
        private const uint16 OP_CONSTANT            = 43;
        private const uint16 OP_FUNCTION            = 54;
        private const uint16 OP_FUNCTION_END        = 56;
        private const uint16 OP_VARIABLE            = 59;
        private const uint16 OP_LOAD                = 61;
        private const uint16 OP_STORE               = 62;
        private const uint16 OP_ACCESS_CHAIN        = 65;
        private const uint16 OP_COMPOSITE_CONSTRUCT = 80;
        private const uint16 OP_COMPOSITE_EXTRACT   = 81;
        private const uint16 OP_EXT_INST_IMPORT     = 11;
        private const uint16 OP_EXT_INST            = 12;
        private const uint16 OP_CONVERT_S_TO_F      = 111;
        private const uint16 OP_S_NEGATE            = 126;
        private const uint16 OP_F_NEGATE            = 127;
        private const uint16 OP_I_ADD               = 128;
        private const uint16 OP_F_ADD               = 129;
        private const uint16 OP_I_SUB               = 130;
        private const uint16 OP_F_SUB               = 131;
        private const uint16 OP_I_MUL               = 132;
        private const uint16 OP_F_MUL               = 133;
        private const uint16 OP_S_DIV               = 135;
        private const uint16 OP_F_DIV               = 136;
        private const uint16 OP_S_MOD               = 139;
        private const uint16 OP_F_MOD               = 141;
        private const uint16 OP_LABEL               = 248;
        private const uint16 OP_RETURN              = 253;

        private uint32 next_id = 1;
        private GenericArray<uint32> type_words;
        private GenericArray<uint32> fn_words;
        private GenericArray<uint32> var_words;
        private GenericArray<uint32> const_keys;
        private GenericArray<uint32> const_types;
        private GenericArray<uint32> const_ids;

        private GenericArray<string> local_names;
        private GenericArray<uint32> local_ptr_ids;
        private GenericArray<uint32> local_ty_ids;

        private uint32 ty_void = 0;
        private uint32 ty_fn_void = 0;
        private uint32 ty_f32 = 0;
        private uint32 ty_i32 = 0;
        private uint32 ty_v4f32 = 0;
        private uint32 ty_ptr_out_v4 = 0;
        private uint32 ty_ptr_in_v4 = 0;
        private uint32 ty_ptr_fn_f32 = 0;
        private uint32 ty_ptr_fn_i32 = 0;
        private uint32 ty_ptr_fn_v4 = 0;
        private uint32 out_color_id = 0;
        private uint32 in_coord_id = 0;
        private uint32 ty_block = 0;
        private uint32 ty_ptr_pc_block = 0;
        private uint32 ty_ptr_pc_f32 = 0;
        private uint32 pc_id = 0;
        private bool pc_used = false;
        private bool in_coord_used = false;
        private bool ext_used = false;
        private uint32 ext_set_id = 0;
        private uint32 main_fn_id = 0;

        private uint32 alloc_id () {
            uint32 id = next_id;
            next_id = next_id + 1;
            return id;
        }

        private static void emit_op (GenericArray<uint32> dst, uint16 opcode, uint32[] args) {
            uint32 wc = (uint32) (1 + args.length);
            dst.add ((wc << 16) | (uint32) opcode);
            for (int i = 0; i < args.length; i++)
                dst.add (args[i]);
        }

        private static void emit_str_words (GenericArray<uint32> dst, string s) {
            int n = s.length + 1; // include NUL
            int words = (n + 3) / 4;
            for (int w = 0; w < words; w++) {
                uint32 v = 0;
                for (int b = 0; b < 4; b++) {
                    int idx = w * 4 + b;
                    uint32 ch = (idx < s.length) ? (uint32) s[idx] : 0;
                    v = v | (ch << (b * 8));
                }
                dst.add (v);
            }
        }

        private uint32 get_const (uint32 ty_id, uint32 bits) {
            for (int i = 0; i < const_keys.length; i++) {
                if (const_types[i] == ty_id && const_keys[i] == bits)
                    return const_ids[i];
            }
            uint32 id = alloc_id ();
            const_types.add (ty_id);
            const_keys.add (bits);
            const_ids.add (id);
            emit_op (type_words, OP_CONSTANT, new uint32[] { ty_id, id, bits });
            return id;
        }

        private static uint32 f64_to_f32_bits (uint64 b64) {
            uint32 sign = (uint32) ((b64 >> 63) & 1) << 31;
            int exp64 = (int) ((b64 >> 52) & 0x7FF);
            uint64 mant64 = b64 & 0xFFFFFFFFFFFFFu;
            if (exp64 == 0)
                return sign;
            if (exp64 == 0x7FF)
                return sign | 0x7F800000u | (uint32) (mant64 >> 29);
            int exp32 = exp64 - 1023 + 127;
            if (exp32 <= 0)
                return sign;
            if (exp32 >= 255)
                return sign | 0x7F800000u;
            uint32 mant32 = (uint32) (mant64 >> 29);
            return sign | ((uint32) exp32 << 23) | mant32;
        }

        private uint32 to_f32 (uint32 val_id, uint32 val_ty) {
            if (val_ty == ty_f32)
                return val_id;
            uint32 id = alloc_id ();
            emit_op (fn_words, OP_CONVERT_S_TO_F, new uint32[] { ty_f32, id, val_id });
            return id;
        }

        private void emit_push_constants () {
            if (pc_used)
                return;
            pc_used = true;
            ty_block = alloc_id ();
            ty_ptr_pc_block = alloc_id ();
            ty_ptr_pc_f32 = alloc_id ();
            pc_id = alloc_id ();
            // struct { float time; float width; float height; float pad;
            //          float p0; float p1; float p2; float p3; }
            emit_op (type_words, OP_TYPE_STRUCT, new uint32[] {
                ty_block, ty_f32, ty_f32, ty_f32, ty_f32, ty_f32, ty_f32, ty_f32, ty_f32 });
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_pc_block, 9, ty_block }); // PushConstant=9
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_pc_f32, 9, ty_f32 });
            emit_op (type_words, OP_VARIABLE, new uint32[] { ty_ptr_pc_block, pc_id, 9 });
        }

        private uint32 gen_uniform_member (int member) {
            emit_push_constants ();
            uint32 idx = get_const (ty_i32, (uint32) member);
            uint32 ptr = alloc_id ();
            emit_op (fn_words, OP_ACCESS_CHAIN, new uint32[] { ty_ptr_pc_f32, ptr, pc_id, idx });
            uint32 res = alloc_id ();
            emit_op (fn_words, OP_LOAD, new uint32[] { ty_f32, res, ptr });
            return res;
        }

        private void ensure_frag_coord () {
            if (in_coord_used)
                return;
            in_coord_used = true;
            ty_ptr_in_v4 = alloc_id ();
            in_coord_id = alloc_id ();
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_in_v4, 1, ty_v4f32 });   // Input=1
            // gl_FragCoord: built-in input, usable through frag_coord_x()/y()
            emit_op (type_words, OP_VARIABLE, new uint32[] { ty_ptr_in_v4, in_coord_id, 1 });
        }

        // GLSL.std.450 opcode for the scalar math builtins, or 0 when the name
        // is not one of them.
        private static int ext_opcode (string name, out int argc) {
            argc = 0;
            if (name == "round") { argc = 1; return 1; }
            if (name == "round_even") { argc = 1; return 2; }
            if (name == "trunc") { argc = 1; return 3; }
            if (name == "abs" || name == "fabs") { argc = 1; return 4; }
            if (name == "floor") { argc = 1; return 8; }
            if (name == "ceil") { argc = 1; return 9; }
            if (name == "fract") { argc = 1; return 10; }
            if (name == "sin") { argc = 1; return 13; }
            if (name == "cos") { argc = 1; return 14; }
            if (name == "tan") { argc = 1; return 15; }
            if (name == "pow") { argc = 2; return 26; }
            if (name == "exp") { argc = 1; return 27; }
            if (name == "log") { argc = 1; return 28; }
            if (name == "exp2") { argc = 1; return 29; }
            if (name == "log2") { argc = 1; return 30; }
            if (name == "sqrt") { argc = 1; return 31; }
            if (name == "rsqrt" || name == "inversesqrt") { argc = 1; return 32; }
            if (name == "min") { argc = 2; return 37; }
            if (name == "max") { argc = 2; return 38; }
            if (name == "clamp") { argc = 3; return 43; }
            if (name == "mix") { argc = 3; return 46; }
            if (name == "step") { argc = 2; return 48; }
            if (name == "smoothstep") { argc = 3; return 49; }
            if (name == "fma") { argc = 3; return 50; }
            return 0;
        }

        private uint32 gen_ext_call (int ext_op, int ext_argc, string name, GenericArray<Expr> args, int line, int col, out uint32 out_ty) throws SemanticError {
            if (args.length != ext_argc)
                throw new SemanticError.TYPE_MISMATCH (
                    @"[spirv] $(name)() expects $ext_argc argument(s) at $(line):$(col)");
            var arg_ids = new uint32[ext_argc];
            for (int k = 0; k < ext_argc; k++) {
                uint32 at = 0;
                uint32 av = gen_expr (args[k], out at);
                arg_ids[k] = to_f32 (av, at);
            }
            out_ty = ty_f32;
            return gen_ext (ext_op, arg_ids);
        }

        private uint32 gen_ext (int ext_op, uint32[] args) {
            if (!ext_used) {
                ext_used = true;
                ext_set_id = alloc_id ();
            }
            uint32 res = alloc_id ();
            var a = new uint32[4 + args.length];
            a[0] = ty_f32;
            a[1] = res;
            a[2] = ext_set_id;
            a[3] = (uint32) ext_op;
            for (int i = 0; i < args.length; i++)
                a[4 + i] = args[i];
            emit_op (fn_words, OP_EXT_INST, a);
            return res;
        }

        // SPIR-V expression lowering recurses once per operator, so a
        // pathologically nested expression must be a diagnostic rather than a
        // compiler stack overflow (the AST/RA backends use the same budget).
        private const int MAX_EXPR_DEPTH = 400;
        private int expr_depth = 0;

        private uint32 gen_expr (Expr e, out uint32 out_ty) throws SemanticError {
            if (expr_depth >= MAX_EXPR_DEPTH) {
                out_ty = ty_void;
                throw new SemanticError.TYPE_MISMATCH (
                    @"[spirv] expression nested too deeply (more than $(MAX_EXPR_DEPTH) levels) at $(e.line):$(e.column)");
            }
            expr_depth++;
            try {
                return gen_expr_node (e, out out_ty);
            } finally {
                expr_depth--;
            }
        }

        private uint32 gen_expr_node (Expr e, out uint32 out_ty) throws SemanticError {
            if (e is IntLiteral) {
                var il = (IntLiteral) e;
                out_ty = ty_i32;
                return get_const (ty_i32, (uint32) (int32) il.value);
            }
            if (e is FloatLiteral) {
                var fl = (FloatLiteral) e;
                out_ty = ty_f32;
                uint32 bits = fl.is_float32 ? (uint32) fl.bits : f64_to_f32_bits (fl.bits);
                return get_const (ty_f32, bits);
            }
            if (e is VarRef) {
                var vr = (VarRef) e;
                for (int i = local_names.length - 1; i >= 0; i--) {
                    if (local_names[i] == vr.name) {
                        uint32 res = alloc_id ();
                        out_ty = local_ty_ids[i];
                        emit_op (fn_words, OP_LOAD, new uint32[] { out_ty, res, local_ptr_ids[i] });
                        return res;
                    }
                }
                throw new SemanticError.UNKNOWN_VARIABLE (@"[spirv] unknown variable '$(vr.name)' at $(vr.line):$(vr.column)");
            }
            if (e is UnaryExpr) {
                var ue = (UnaryExpr) e;
                uint32 ot = 0;
                uint32 ov = gen_expr (ue.operand, out ot);
                if (ue.op == "-") {
                    uint32 res = alloc_id ();
                    out_ty = ot;
                    uint16 opc = (ot == ty_f32) ? OP_F_NEGATE : OP_S_NEGATE;
                    emit_op (fn_words, opc, new uint32[] { ot, res, ov });
                    return res;
                }
                throw new SemanticError.TYPE_MISMATCH (@"[spirv] unsupported unary op '$(ue.op)' at $(ue.line):$(ue.column)");
            }
            if (e is BinaryExpr) {
                var be = (BinaryExpr) e;
                uint32 lt = 0;
                uint32 rt = 0;
                uint32 lv = gen_expr (be.left, out lt);
                uint32 rv = gen_expr (be.right, out rt);
                if (lt != rt && (lt == ty_f32 || rt == ty_f32)) {
                    lv = to_f32 (lv, lt);
                    rv = to_f32 (rv, rt);
                    lt = ty_f32;
                    rt = ty_f32;
                }
                if (lt != rt || (lt != ty_f32 && lt != ty_i32))
                    throw new SemanticError.TYPE_MISMATCH (@"[spirv] incompatible binary operands at $(be.line):$(be.column)");
                uint16 opc = 0;
                bool is_f = (lt == ty_f32);
                if (be.op == "+") opc = is_f ? OP_F_ADD : OP_I_ADD;
                else if (be.op == "-") opc = is_f ? OP_F_SUB : OP_I_SUB;
                else if (be.op == "*") opc = is_f ? OP_F_MUL : OP_I_MUL;
                else if (be.op == "/") opc = is_f ? OP_F_DIV : OP_S_DIV;
                else if (be.op == "%") opc = is_f ? OP_F_MOD : OP_S_MOD;
                else throw new SemanticError.TYPE_MISMATCH (@"[spirv] unsupported binary op '$(be.op)' at $(be.line):$(be.column)");
                uint32 res = alloc_id ();
                out_ty = lt;
                emit_op (fn_words, opc, new uint32[] { lt, res, lv, rv });
                return res;
            }
            if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                bool is_math_recv = false;
                if (mc.target is VarRef) {
                    string vn = ((VarRef) mc.target).name;
                    is_math_recv = (vn == "Math" || vn == "double" || vn == "float");
                } else if (mc.target is MemberAccessExpr) {
                    is_math_recv = (((MemberAccessExpr) mc.target).member == "Math");
                }
                if (is_math_recv) {
                    string mn = mc.method_name;
                    if (mn == "sqrtf") mn = "sqrt";
                    else if (mn == "floorf") mn = "floor";
                    else if (mn == "ceilf") mn = "ceil";
                    else if (mn == "truncf") mn = "trunc";
                    else if (mn == "roundf") mn = "round";
                    else if (mn == "fabsf") mn = "fabs";
                    else if (mn == "fmax" || mn == "fmaxf") mn = "max";
                    else if (mn == "fmin" || mn == "fminf") mn = "min";
                    else if (mn == "powf") mn = "pow";
                    else if (mn == "expf") mn = "exp";
                    else if (mn == "logf") mn = "log";
                    else if (mn == "sinf") mn = "sin";
                    else if (mn == "cosf") mn = "cos";
                    else if (mn == "tanf") mn = "tan";
                    int ext_argc = 0;
                    int ext_op = ext_opcode (mn, out ext_argc);
                    if (ext_op != 0)
                        return gen_ext_call (ext_op, ext_argc, mc.method_name, mc.args, mc.line, mc.column, out out_ty);
                }
            }
            if (e is CallExpr) {
                var ce = (CallExpr) e;
                if ((ce.callee == "frag_coord_x" || ce.callee == "frag_coord_y"
                     || ce.callee == "frag_coord_z" || ce.callee == "frag_coord_w")
                    && ce.args.length == 0) {
                    ensure_frag_coord ();
                    uint32 loaded = alloc_id ();
                    emit_op (fn_words, OP_LOAD, new uint32[] { ty_v4f32, loaded, in_coord_id });
                    int comp = 0;
                    if (ce.callee == "frag_coord_y") comp = 1;
                    else if (ce.callee == "frag_coord_z") comp = 2;
                    else if (ce.callee == "frag_coord_w") comp = 3;
                    uint32 res = alloc_id ();
                    out_ty = ty_f32;
                    emit_op (fn_words, OP_COMPOSITE_EXTRACT,
                        new uint32[] { ty_f32, res, loaded, (uint32) comp });
                    return res;
                }
                if ((ce.callee == "uniform_time" || ce.callee == "uniform_width"
                     || ce.callee == "uniform_height")
                    && ce.args.length == 0) {
                    int member = 0;
                    if (ce.callee == "uniform_width") member = 1;
                    else if (ce.callee == "uniform_height") member = 2;
                    out_ty = ty_f32;
                    return gen_uniform_member (member);
                }
                if ((ce.callee == "uniform_p0" || ce.callee == "uniform_p1"
                     || ce.callee == "uniform_p2" || ce.callee == "uniform_p3")
                    && ce.args.length == 0) {
                    int member = 4;
                    if (ce.callee == "uniform_p1") member = 5;
                    else if (ce.callee == "uniform_p2") member = 6;
                    else if (ce.callee == "uniform_p3") member = 7;
                    out_ty = ty_f32;
                    return gen_uniform_member (member);
                }
                int ext_argc = 0;
                int ext_op = ext_opcode (ce.callee, out ext_argc);
                if (ext_op != 0)
                    return gen_ext_call (ext_op, ext_argc, ce.callee, ce.args, ce.line, ce.column, out out_ty);
                if (ce.callee == "vec4" && ce.args.length == 4) {
                    var comps = new uint32[4];
                    for (int k = 0; k < 4; k++) {
                        uint32 at = 0;
                        uint32 av = gen_expr (ce.args[k], out at);
                        comps[k] = to_f32 (av, at);
                    }
                    uint32 res = alloc_id ();
                    out_ty = ty_v4f32;
                    emit_op (fn_words, OP_COMPOSITE_CONSTRUCT,
                        new uint32[] { ty_v4f32, res, comps[0], comps[1], comps[2], comps[3] });
                    return res;
                }
                throw new SemanticError.UNKNOWN_FUNCTION (@"[spirv] unsupported call '$(ce.callee)' at $(ce.line):$(ce.column)");
            }
            throw new SemanticError.TYPE_MISMATCH (@"[spirv] non-shader expression at $(e.line):$(e.column)");
        }

        private void gen_stmt (Statement s) throws SemanticError {
            if (s is VarDeclStatement) {
                var vd = (VarDeclStatement) s;
                uint32 vty = ty_f32;
                uint32 pty = ty_ptr_fn_f32;
                if (vd.decl_type_name == "int" || vd.decl_type_name == "int32") {
                    vty = ty_i32;
                    pty = ty_ptr_fn_i32;
                } else if (vd.decl_type_name == "vec4") {
                    vty = ty_v4f32;
                    pty = ty_ptr_fn_v4;
                }
                uint32 init_id = 0;
                if (vd.init != null) {
                    uint32 it = 0;
                    init_id = gen_expr (vd.init, out it);
                    if (vd.infer_type) {
                        vty = it;
                        pty = (it == ty_i32) ? ty_ptr_fn_i32 : ((it == ty_v4f32) ? ty_ptr_fn_v4 : ty_ptr_fn_f32);
                    } else if (vty == ty_f32 && it == ty_i32) {
                        init_id = to_f32 (init_id, it);
                    }
                }
                uint32 pid = alloc_id ();
                emit_op (var_words, OP_VARIABLE, new uint32[] { pty, pid, 7 }); // Function storage class = 7
                local_names.add (vd.name);
                local_ptr_ids.add (pid);
                local_ty_ids.add (vty);
                if (init_id != 0)
                    emit_op (fn_words, OP_STORE, new uint32[] { pid, init_id });
                return;
            }
            if (s is AssignStatement) {
                var asg = (AssignStatement) s;
                uint32 it = 0;
                uint32 val_id = gen_expr (asg.value, out it);
                for (int i = local_names.length - 1; i >= 0; i--) {
                    if (local_names[i] == asg.name) {
                        if (local_ty_ids[i] == ty_f32 && it == ty_i32)
                            val_id = to_f32 (val_id, it);
                        emit_op (fn_words, OP_STORE, new uint32[] { local_ptr_ids[i], val_id });
                        return;
                    }
                }
                throw new SemanticError.UNKNOWN_VARIABLE (@"[spirv] unknown variable '$(asg.name)' at $(asg.line):$(asg.column)");
            }
            if (s is ExprStatement) {
                var es = (ExprStatement) s;
                if (es.expr is CallExpr) {
                    var ce = (CallExpr) es.expr;
                    if (ce.callee == "frag_color" && ce.args.length == 4) {
                        var comps = new uint32[4];
                        for (int k = 0; k < 4; k++) {
                            uint32 at = 0;
                            uint32 av = gen_expr (ce.args[k], out at);
                            comps[k] = to_f32 (av, at);
                        }
                        uint32 vec = alloc_id ();
                        emit_op (fn_words, OP_COMPOSITE_CONSTRUCT,
                            new uint32[] { ty_v4f32, vec, comps[0], comps[1], comps[2], comps[3] });
                        emit_op (fn_words, OP_STORE, new uint32[] { out_color_id, vec });
                        return;
                    }
                }
                uint32 dt = 0;
                gen_expr (es.expr, out dt);
                return;
            }
            if (s is ReturnStatement) {
                var rs = (ReturnStatement) s;
                if (rs.value != null) {
                    uint32 rt = 0;
                    uint32 rv = gen_expr (rs.value, out rt);
                    if (rt == ty_v4f32)
                        emit_op (fn_words, OP_STORE, new uint32[] { out_color_id, rv });
                }
                emit_op (fn_words, OP_RETURN, new uint32[0]);
                return;
            }
            throw new SemanticError.TYPE_MISMATCH (@"[spirv] unsupported statement in shader at $(s.line):$(s.column)");
        }

        // Program always carries the synthesized root; it is not a user type.
        private static bool is_builtin_root (ClassDecl cd) {
            return cd.name == "Object" && cd.base_name == ""
                && cd.fields.length == 0 && cd.signals.length == 0 && cd.dtor == null;
        }

        public uint8[] generate (Program prog) throws SemanticError {
            int user_classes = 0;
            for (int i = 0; i < prog.classes.length; i++) {
                if (!is_builtin_root (prog.classes[i]))
                    user_classes++;
            }
            if (user_classes > 0 || prog.interfaces.length > 0 || prog.structs.length > 0)
                throw new SemanticError.TYPE_MISMATCH ("[spirv] classes/structs/interfaces are not supported in shader target");
            var main_fn = prog.find ("main");
            if (main_fn == null)
                throw new SemanticError.TYPE_MISMATCH ("[spirv] shader must define main()");

            next_id = 1;
            type_words = new GenericArray<uint32> ();
            fn_words = new GenericArray<uint32> ();
            var_words = new GenericArray<uint32> ();
            const_keys = new GenericArray<uint32> ();
            const_types = new GenericArray<uint32> ();
            const_ids = new GenericArray<uint32> ();
            local_names = new GenericArray<string> ();
            local_ptr_ids = new GenericArray<uint32> ();
            local_ty_ids = new GenericArray<uint32> ();

            pc_used = false;
            in_coord_used = false;
            ext_used = false;
            ty_void = alloc_id ();
            ty_fn_void = alloc_id ();
            ty_f32 = alloc_id ();
            ty_i32 = alloc_id ();
            ty_v4f32 = alloc_id ();
            ty_ptr_out_v4 = alloc_id ();
            ty_ptr_fn_f32 = alloc_id ();
            ty_ptr_fn_i32 = alloc_id ();
            ty_ptr_fn_v4 = alloc_id ();
            out_color_id = alloc_id ();
            main_fn_id = alloc_id ();
            uint32 entry_lbl = alloc_id ();

            emit_op (type_words, OP_TYPE_VOID, new uint32[] { ty_void });
            emit_op (type_words, OP_TYPE_FUNCTION, new uint32[] { ty_fn_void, ty_void });
            emit_op (type_words, OP_TYPE_FLOAT, new uint32[] { ty_f32, 32 });
            emit_op (type_words, OP_TYPE_INT, new uint32[] { ty_i32, 32, 1 });
            emit_op (type_words, OP_TYPE_VECTOR, new uint32[] { ty_v4f32, ty_f32, 4 });
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_out_v4, 3, ty_v4f32 });  // Output=3
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_fn_f32, 7, ty_f32 });   // Function=7
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_fn_i32, 7, ty_i32 });
            emit_op (type_words, OP_TYPE_POINTER, new uint32[] { ty_ptr_fn_v4, 7, ty_v4f32 });
            emit_op (type_words, OP_VARIABLE, new uint32[] { ty_ptr_out_v4, out_color_id, 3 });

            bool has_ret = false;
            for (int i = 0; i < main_fn.body.length; i++) {
                if (main_fn.body[i] is ReturnStatement)
                    has_ret = true;
                gen_stmt (main_fn.body[i]);
            }
            if (!has_ret)
                emit_op (fn_words, OP_RETURN, new uint32[0]);

            var words = new GenericArray<uint32> ();
            // 5-word SPIR-V 1.0 header
            words.add (0x07230203u);
            words.add (0x00010000u);
            words.add (0x00000000u);
            words.add (next_id);
            words.add (0x00000000u);

            emit_op (words, OP_CAPABILITY, new uint32[] { 1 }); // Shader
            if (ext_used) {
                var ext_str = new GenericArray<uint32> ();
                emit_str_words (ext_str, "GLSL.std.450");
                words.add (((uint32) (2 + ext_str.length) << 16) | (uint32) OP_EXT_INST_IMPORT);
                words.add (ext_set_id);
                for (int i = 0; i < ext_str.length; i++)
                    words.add (ext_str[i]);
            }
            emit_op (words, OP_MEMORY_MODEL, new uint32[] { 0, 1 }); // Logical, GLSL450

            // OpEntryPoint Fragment %main "main" %out_color [%in_coord]
            var ep_str_words = new GenericArray<uint32> ();
            emit_str_words (ep_str_words, "main");
            uint32 ep_wc = (uint32) ((in_coord_used ? 5 : 4) + ep_str_words.length);
            words.add ((ep_wc << 16) | (uint32) OP_ENTRY_POINT);
            words.add (4); // Fragment
            words.add (main_fn_id);
            for (int i = 0; i < ep_str_words.length; i++)
                words.add (ep_str_words[i]);
            words.add (out_color_id);
            if (in_coord_used)
                words.add (in_coord_id);

            emit_op (words, OP_EXECUTION_MODE, new uint32[] { main_fn_id, 7 }); // OriginUpperLeft
            emit_op (words, OP_DECORATE, new uint32[] { out_color_id, 30, 0 }); // Location 0
            if (in_coord_used)
                emit_op (words, OP_DECORATE, new uint32[] { in_coord_id, 11, 15 }); // BuiltIn FragCoord
            if (pc_used) {
                emit_op (words, OP_DECORATE, new uint32[] { ty_block, 2, 0 }); // Block
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 0, 35, 0 });  // Offset 0
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 1, 35, 4 });  // Offset 4
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 2, 35, 8 });  // Offset 8
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 3, 35, 12 }); // Offset 12
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 4, 35, 16 }); // Offset 16
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 5, 35, 20 }); // Offset 20
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 6, 35, 24 }); // Offset 24
                emit_op (words, OP_MEMBER_DECORATE, new uint32[] { ty_block, 7, 35, 28 }); // Offset 28
            }

            for (int i = 0; i < type_words.length; i++)
                words.add (type_words[i]);

            emit_op (words, OP_FUNCTION, new uint32[] { ty_void, main_fn_id, 0, ty_fn_void });
            emit_op (words, OP_LABEL, new uint32[] { entry_lbl });
            for (int i = 0; i < var_words.length; i++)
                words.add (var_words[i]);
            for (int i = 0; i < fn_words.length; i++)
                words.add (fn_words[i]);
            emit_op (words, OP_FUNCTION_END, new uint32[0]);

            var out_bytes = new uint8[words.length * 4];
            for (int i = 0; i < words.length; i++) {
                uint32 w = words[i];
                out_bytes[i * 4 + 0] = (uint8) (w & 0xFF);
                out_bytes[i * 4 + 1] = (uint8) ((w >> 8) & 0xFF);
                out_bytes[i * 4 + 2] = (uint8) ((w >> 16) & 0xFF);
                out_bytes[i * 4 + 3] = (uint8) ((w >> 24) & 0xFF);
            }
            return out_bytes;
        }
    }
}
