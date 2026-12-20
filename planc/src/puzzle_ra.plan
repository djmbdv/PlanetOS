// Pereira & Palsberg (PLDI 2008) Puzzle-Solving Register Allocator + 3-address IR
// for planc (-O2). Lowers eligible scalar/array functions to register-to-register
// x86-64 code, falling back to the standard AST codegen for unsupported constructs.

namespace Planc {

    public enum IROp {
        MOV_IMM,
        MOV,
        UNARY,
        BIN,
        BIN_IMM,
        MULHI,
        CMP_JMP_FALSE,
        CMP_IMM_JMP_FALSE,
        TEST_JMP_FALSE,
        JMP,
        RET,
        RET_VOID,
        CALL,
        TRE_JUMP,
        TAIL_CALL,
        CALL_VTABLE,
        VPTR_CMP_JMP_FALSE,
        NULL_CHECK,
        FLD_LOAD,
        FLD_STORE,
        GLB_LOAD,
        GLB_STORE,
        CLS_NEW,
        ARR_NEW,
        ARR_STACK,
        ARR_LOAD,
        ARR_STORE,
        ARR_LEN,
        BOUNDS_PANIC,
        SIMD_ARR_REDUCE,
        SIMD_ARR_COPY,
        SIMD_ARR_FILL,
        SIMD_ARR_AXPY,
        SIMD_ARR_BINOP,
        FP_IMM,
        FP_UNARY,
        FP_BIN,
        FP_FMA,
        FP_CAST,
        FP_CMP_JMP_FALSE,
        FP_CMP_SET,
        PRINT_STR,
        PRINT_INT
    }

    public class IRInst : Object {
        public IROp op;
        public int dst = -1;
        public int lhs = -1;
        public int rhs = -1;
        public int aux1 = -1;
        public int aux2 = -1;
        public int aux3 = -1;
        public int aux4 = -1;
        public int64 imm = 0;
        public string sop = "";
        public string str_val = "";
        public int target_bb = -1;
        public bool is_unsigned = false;
        public bool is_32bit = false;
        public bool bounds_check = true;
        public GenericArray<int> args = new GenericArray<int> ();
    }

    public class IRBlock : Object {
        public int id;
        public GenericArray<IRInst> insts = new GenericArray<IRInst> ();
        public GenericArray<int> succs = new GenericArray<int> ();
        public GenericArray<int> preds = new GenericArray<int> ();
        public Label? label = null;

        public IRBlock (int id) {
            this.id = id;
        }
    }

    public sealed class PuzzleRA : Object {
        // 12 allocatable GPRs (R10, R11 are scratch; RSP, RBP are stack/frame).
        // Indices 0..6: caller-saved (RAX, RCX, RDX, RSI, RDI, R8, R9)
        // Indices 7..11: callee-saved (RBX, R12, R13, R14, R15)
        private const int NUM_PHYS = 12;
        private const int FIRST_CALLEE = 7;

        private static Reg phys_to_reg (int p) {
            switch (p) {
                case 0: return Reg.RAX;
                case 1: return Reg.RCX;
                case 2: return Reg.RDX;
                case 3: return Reg.RSI;
                case 4: return Reg.RDI;
                case 5: return Reg.R8;
                case 6: return Reg.R9;
                case 7: return Reg.RBX;
                case 8: return Reg.R12;
                case 9: return Reg.R13;
                case 10: return Reg.R14;
                default: return Reg.R15;
            }
        }

        private static int abi_arg_phys (int idx) {
            switch (idx) {
                case 0: return 4; // RDI
                case 1: return 3; // RSI
                case 2: return 2; // RDX
                case 3: return 1; // RCX
                case 4: return 5; // R8
                default: return 6; // R9
            }
        }

        private Emitter emitter;
        private Program program;
        private bool bounds_check;
        private bool program_uses_heap;
        private Label bounds_panic_label;
        private bool abi_stable_classes;
        private GenericArray<string> weak_used_classes;
        private Label null_panic_label;
        private GenericArray<string> global_names;
        private GenericArray<ValaType> global_types;
        private GenericArray<string> global_type_names;
        private GenericArray<int> global_offsets;
        private GenericArray<PatchSpace> global_spaces;
        public bool used_write_str = false;
        public bool used_write_int = false;
        public bool used_bounds_panic = false;
        public bool used_null_panic = false;
        // Set when a function indexes an array whose element layout could not
        // be established: the caller then keeps that function on the AST
        // backend instead of guessing a stride.
        public bool unsupported_layout = false;

        private GenericArray<IRBlock> blocks = new GenericArray<IRBlock> ();
        private int cur_bb = 0;
        private int next_vreg = 0;
        private GenericArray<int> vreg_weight = new GenericArray<int> ();
        private GenericArray<bool> vreg_is_arr = new GenericArray<bool> ();
        private GenericArray<bool> vreg_is_unsigned = new GenericArray<bool> ();
        private GenericArray<bool> vreg_is_u32 = new GenericArray<bool> ();
        private GenericArray<bool> vreg_is_fp = new GenericArray<bool> ();
        private GenericArray<bool> vreg_is_f32 = new GenericArray<bool> ();
        private GenericArray<int> vreg_arr_fp = new GenericArray<int> (); // 0=int/ref, 1=float, 2=double
        private bool[] used_callee_xmm = new bool[10];
        // Packed element layout of an array vreg (an ElemLayout kind).
        // `vreg_elem_known` says whether the layout was established; an array of
        // unknown layout may not be indexed here, because indexing with the wrong
        // stride corrupts memory.
        private GenericArray<int> vreg_elem_kind = new GenericArray<int> ();
        private GenericArray<bool> vreg_elem_known = new GenericArray<bool> ();
        private int loop_weight = 1;

        private GenericArray<string> var_names = new GenericArray<string> ();
        private GenericArray<int> var_vregs = new GenericArray<int> ();
        private GenericArray<ValaType> var_types = new GenericArray<ValaType> ();
        private GenericArray<string> var_tnames = new GenericArray<string> ();

        private GenericArray<int> break_bbs = new GenericArray<int> ();
        private GenericArray<int> continue_bbs = new GenericArray<int> ();
        private GenericArray<int> arr_locals = new GenericArray<int> ();
        private GenericArray<int> ref_locals = new GenericArray<int> ();
        private int stack_arr_bytes = 0;
        private string cur_fn_name = "";
        private string cur_fn_file = "";
        private Function? cur_fn = null;
        private bool cur_warn_unused = false;
        private string cur_owner_class = "";
        private GenericArray<bool> var_used = new GenericArray<bool> ();
        private GenericArray<int> var_decl_line = new GenericArray<int> ();
        private GenericArray<int> var_decl_col = new GenericArray<int> ();

        private void mark_var_used (int vi) {
            if (inline_depth == 0 && vi >= 0 && vi < var_used.length)
                var_used[vi] = true;
        }

        private void push_var_meta (int line, int col, bool used = false) {
            if (inline_depth != 0) return;
            var_used.add (used);
            var_decl_line.add (line);
            var_decl_col.add (col);
        }

        private void pop_vars_lower (int mark) {
            if (cur_warn_unused && inline_depth == 0 && cur_fn != null) {
                for (int i = mark; i < var_names.length && i < var_used.length; i++) {
                    string vn = var_names[i];
                    if (!var_used[i] && !vn.has_prefix ("_") && !vn.has_prefix ("#")
                        && !Effects.holds (cur_fn.source_reads, vn)) {
                        string loc = (cur_fn_file != "")
                            ? @"$cur_fn_file:$(var_decl_line[i]):$(var_decl_col[i])"
                            : @"$(var_decl_line[i]):$(var_decl_col[i])";
                        Host.eprintln (@"planc: warning: unused variable '$vn' at $loc");
                    }
                }
            }
            var_names.length = mark;
            var_vregs.length = mark;
            var_types.length = mark;
            var_tnames.length = mark;
            if (inline_depth == 0 && var_used.length > mark) {
                var_used.length = mark;
                var_decl_line.length = mark;
                var_decl_col.length = mark;
            }
        }
        private int cur_nparams = 0;
        private int check_block_depth = 0;
        private int tre_loop_bb = -1;
        private int tre_acc_vreg = -1;
        private int inline_depth = 0;
        private int inline_ret_bb = -1;
        private int inline_ret_dst = -1;
        private bool in_unswitch = false;
        private string unswitch_var = "";
        private int unswitch_slot = -1;
        private string unswitch_impl = "";
        private bool cha_computed = false;
        private bool cha_valid = false;
        private GenericArray<string> cha_instantiated = new GenericArray<string> ();

        // Compile-time Bounds Check Elimination (BCE) state
        private GenericArray<int> bce_arr_vregs = new GenericArray<int> ();
        private GenericArray<int> bce_arr_const = new GenericArray<int> ();
        private GenericArray<int> bce_arr_var = new GenericArray<int> ();
        private GenericArray<int> bce_arr_off = new GenericArray<int> ();
        private GenericArray<int> bce_arr_ma = new GenericArray<int> ();
        private GenericArray<int> bce_arr_mb = new GenericArray<int> ();
        private GenericArray<int> bce_nonneg = new GenericArray<int> ();
        private GenericArray<int> bce_mul_v = new GenericArray<int> ();
        private GenericArray<int> bce_mul_a = new GenericArray<int> ();
        private GenericArray<int> bce_mul_b = new GenericArray<int> ();
        private GenericArray<int> bce_bnd_vreg = new GenericArray<int> ();
        private GenericArray<int> bce_bnd_min = new GenericArray<int> ();
        private GenericArray<int> bce_len_alias_v = new GenericArray<int> ();
        private GenericArray<int> bce_len_alias_arr = new GenericArray<int> ();
        private GenericArray<int> bce_bnd_max_c = new GenericArray<int> ();
        private GenericArray<int> bce_bnd_max_v = new GenericArray<int> ();
        private GenericArray<int> bce_bnd_max_off = new GenericArray<int> ();
        private GenericArray<int> bce_bnd_max_arr = new GenericArray<int> ();

        private PuzzleRA (Emitter emitter, Program program, bool bounds_check,
                          bool program_uses_heap, Label bounds_panic_label,
                          bool abi_stable_classes, GenericArray<string> weak_used_classes,
                          Label null_panic_label,
                          GenericArray<string> global_names, GenericArray<ValaType> global_types,
                          GenericArray<string> global_type_names, GenericArray<int> global_offsets,
                          GenericArray<PatchSpace> global_spaces) {
            this.emitter = emitter;
            this.program = program;
            this.bounds_check = bounds_check;
            this.program_uses_heap = program_uses_heap;
            this.bounds_panic_label = bounds_panic_label;
            this.abi_stable_classes = abi_stable_classes;
            this.weak_used_classes = weak_used_classes;
            this.null_panic_label = null_panic_label;
            this.global_names = global_names;
            this.global_types = global_types;
            this.global_type_names = global_type_names;
            this.global_offsets = global_offsets;
            this.global_spaces = global_spaces;
        }

        private int lookup_scalar_global (string name) {
            for (int i = 0; i < global_names.length; i++) {
                if (global_names[i] == name) {
                    var gt = global_types[i];
                    if ((gt == ValaType.INT || gt == ValaType.BOOL || gt == ValaType.FLOAT || gt == ValaType.DOUBLE)
                        && is_supported_type (program, gt, global_type_names[i]))
                        return i;
                    return -1;
                }
            }
            return -1;
        }

        private int new_bb () {
            int id = blocks.length;
            blocks.add (new IRBlock (id));
            return id;
        }

        private int new_vreg (bool is_arr = false, bool is_u = false, bool is_u32 = false,
                              bool is_fp = false, bool is_f32 = false) {
            int v = next_vreg++;
            vreg_weight.add (0);
            vreg_is_arr.add (is_arr);
            vreg_is_unsigned.add (is_u);
            vreg_is_u32.add (is_u32);
            vreg_elem_kind.add (ElemLayout.SLOT);
            vreg_elem_known.add (false);
            vreg_is_fp.add (is_fp);
            vreg_is_f32.add (is_f32);
            vreg_arr_fp.add (0);
            return v;
        }

        private static int arr_fp_of_name (string tname) {
            string b = tname;
            if (b.has_suffix ("?")) b = b.substring (0, b.length - 1);
            if (b.has_suffix ("[]")) b = b.substring (0, b.length - 2);
            if (b == "float") return 1;
            if (b == "double") return 2;
            return 0;
        }

        // Layout of an array local: its declared element name, else the `new`
        // that filled it, else the array it aliases, else the callee's return
        // type. An unknown array (nothing above applies) is refused by the
        // index lowering rather than guessed.
        private int arr_kind_of_init (string decl_tname, Expr? init) {
            if (decl_tname != "")
                return ElemLayout.kind (decl_tname);
            if (init is ArrayNewExpr)
                return ElemLayout.kind (((ArrayNewExpr) init).elem_type_name);
            if (init is VarRef) {
                int si = lookup_var (((VarRef) init).name);
                if (si >= 0 && vreg_elem_known[var_vregs[si]])
                    return vreg_elem_kind[var_vregs[si]];
            }
            if (init is CallExpr) {
                unowned var cf = program.find (((CallExpr) init).callee);
                if (cf != null && cf.return_type == ValaType.ARRAY)
                    return ElemLayout.kind (cf.return_type_name);
            }
            return -1;
        }

        private void set_elem_kind (int v, int kind) {
            if (v < 0 || v >= vreg_elem_kind.length || kind < 0)
                return;
            vreg_elem_kind[v] = kind;
            vreg_elem_known[v] = true;
        }

        private void touch_vreg (int v) {
            if (v >= 0 && v < vreg_weight.length)
                vreg_weight[v] = vreg_weight[v] + loop_weight;
        }

        private void emit_ir (IRInst ins) {
            touch_vreg (ins.dst);
            touch_vreg (ins.lhs);
            touch_vreg (ins.rhs);
            for (int i = 0; i < ins.args.length; i++)
                touch_vreg (ins.args[i]);
            blocks[cur_bb].insts.add (ins);
        }

        private int lookup_var (string name) {
            for (int i = var_names.length - 1; i >= 0; i--) {
                if (var_names[i] == name)
                    return i;
            }
            return -1;
        }

        private static bool is_supported_type (Program program, ValaType t, string tname) {
            if (t == ValaType.BOOL || t == ValaType.FLOAT || t == ValaType.DOUBLE) return true;
            if (t == ValaType.INT) {
                return tname == "" || tname == "int" || tname == "int64"
                    || tname == "long" || tname == "uint" || tname == "uint64"
                    || tname == "ulong" || tname == "int32" || tname == "uint32"
                    || tname == "int16" || tname == "short" || tname == "uint16" || tname == "ushort"
                    || tname == "int8" || tname == "char" || tname == "uint8" || tname == "uchar";
            }
            if (t == ValaType.ARRAY) {
                return tname == "" || tname == "int" || tname == "int64" || tname == "long"
                    || tname == "int[]" || tname == "int64[]" || tname == "long[]"
                    || tname == "float" || tname == "float[]" || tname == "double" || tname == "double[]"
                    || ElemLayout.is_packed (tname);
            }
            if (t == ValaType.CLASS && tname != "") {
                unowned var cd = program.find_class (tname);
                return cd != null && !cd.is_compact;
            }
            return false;
        }

        private bool has_weak_slot (ClassDecl cd) {
            if (cd.is_compact) return false;
            if (cd.name == "__PlancPtr" || cd.name.has_prefix ("GenericArray__")
                || cd.name.has_prefix ("Channel__"))
                return false;
            if (abi_stable_classes) return true;
            for (int i = 0; i < weak_used_classes.length; i++) {
                if (weak_used_classes[i] == cd.name)
                    return true;
            }
            return false;
        }

        private int class_total_field_slots (ClassDecl cd, out bool ok) {
            ok = false;
            if (cd.is_compact) return 0;
            int n = has_weak_slot (cd) ? 1 : 0;
            if (cd.base_name != "") {
                unowned var b = program.find_class (cd.base_name);
                if (b == null) return 0;
                bool bok = false;
                n = class_total_field_slots (b, out bok);
                if (!bok) return 0;
            }
            foreach (var fld in cd.fields) {
                if (!fld.is_static) {
                    if (fld.fixed_len > 0 || fld.field_type == ValaType.STRUCT)
                        return 0;
                    n += 1;
                }
            }
            ok = true;
            return n;
        }

        private int class_field_offset_bytes (ClassDecl? cd, string fname, out ClassField? found_fld) {
            found_fld = null;
            if (cd == null || cd.is_compact) return -1;
            int n = has_weak_slot (cd) ? 1 : 0;
            if (cd.base_name != "") {
                unowned var b = program.find_class (cd.base_name);
                if (b == null) return -1;
                int base_off = class_field_offset_bytes (b, fname, out found_fld);
                if (found_fld != null)
                    return base_off;
                bool bok = false;
                n = class_total_field_slots (b, out bok);
                if (!bok) return -1;
            }
            foreach (var fld in cd.fields) {
                if (!fld.is_static) {
                    if (fld.name == fname) {
                        found_fld = fld;
                        return 16 + n * 8;
                    }
                    if (fld.fixed_len > 0 || fld.field_type == ValaType.STRUCT)
                        return -1;
                    n += 1;
                }
            }
            return -1;
        }

        private bool is_scalar_field (ClassField fld) {
            return !fld.is_static && fld.fixed_len == 0
                && (fld.field_type == ValaType.INT || fld.field_type == ValaType.BOOL
                    || fld.field_type == ValaType.FLOAT || fld.field_type == ValaType.DOUBLE)
                && is_supported_type (program, fld.field_type, fld.type_name);
        }

        private bool class_has_subclasses (string name) {
            for (int ci = 0; ci < program.classes.length; ci++) {
                unowned var cd = program.classes[ci];
                if (!cd.is_generic_template && cd.base_name == name)
                    return true;
            }
            return false;
        }

        private bool can_devirtualize_method (Function? m, ClassDecl? target_cd) {
            if (m == null) return false;
            if (m.vtable_slot < 0) return true;
            if (target_cd != null && (target_cd.is_sealed || !class_has_subclasses (target_cd.name)))
                return true;
            return false;
        }

        private unowned Function? find_class_method (ClassDecl? cd, string mname) {
            unowned ClassDecl? cur = cd;
            while (cur != null) {
                unowned var m = program.find (cur.name + "." + mname);
                if (m != null)
                    return m;
                if (cur.base_name == "")
                    break;
                cur = program.find_class (cur.base_name);
            }
            return null;
        }

        private bool has_heap_cleanup () {
            return program_uses_heap && (arr_locals.length > 0 || ref_locals.length > 0);
        }

        private bool expr_safe_for_inline (Expr? e, string callee_name) {
            if (e == null) return true;
            if (e is ArrayNewExpr) return false;
            if (e is CallExpr) {
                var c = (CallExpr) e;
                if (c.callee == callee_name || c.callee == cur_fn_name) return false;
                for (int i = 0; i < c.args.length; i++) {
                    if (!expr_safe_for_inline (c.args[i], callee_name)) return false;
                }
            } else if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                if (!expr_safe_for_inline (mc.target, callee_name)) return false;
                for (int i = 0; i < mc.args.length; i++) {
                    if (!expr_safe_for_inline (mc.args[i], callee_name)) return false;
                }
            } else if (e is UnaryExpr) {
                return expr_safe_for_inline (((UnaryExpr) e).operand, callee_name);
            } else if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                return expr_safe_for_inline (b.left, callee_name)
                    && expr_safe_for_inline (b.right, callee_name);
            } else if (e is TypeCheckExpr) {
                return expr_safe_for_inline (((TypeCheckExpr) e).operand, callee_name);
            }
            return true;
        }

        private bool stmt_safe_for_inline (Statement? s, string callee_name) {
            if (s == null) return true;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                for (int i = 0; i < blk.statements.length; i++) {
                    if (!stmt_safe_for_inline (blk.statements[i], callee_name)) return false;
                }
                return true;
            }
            if (s is VarDeclStatement) {
                var d = (VarDeclStatement) s;
                if (d.decl_type == ValaType.ARRAY || d.decl_type == ValaType.CLASS) return false;
                if (d.init is ArrayNewExpr) return false;
                return expr_safe_for_inline (d.init, callee_name);
            }
            if (s is AssignStatement)
                return expr_safe_for_inline (((AssignStatement) s).value, callee_name);
            if (s is FieldAssignStatement)
                return expr_safe_for_inline (((FieldAssignStatement) s).value, callee_name);
            if (s is ReturnStatement)
                return expr_safe_for_inline (((ReturnStatement) s).value, callee_name);
            if (s is ExprStatement)
                return expr_safe_for_inline (((ExprStatement) s).expr, callee_name);
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                return expr_safe_for_inline (ifs.condition, callee_name)
                    && stmt_safe_for_inline (ifs.then_body, callee_name)
                    && stmt_safe_for_inline (ifs.else_body, callee_name);
            }
            if (s is WhileStatement || s is ForStatement || s is ForeachStatement || s is SwitchStatement) return false;
            return true;
        }

        private bool can_inline_callee (Function? fn) {
            if (inline_depth >= 2 || fn == null) return false;
            if (fn.name == cur_fn_name || fn.is_async || fn.is_asm_body || fn.is_ctor
                || fn.is_dtor || fn.is_compact_free || fn.from_lambda != null
                || fn.can_throw || fn.is_varargs)
                return false;
            if (fn.body == null || fn.body.length == 0 || fn.body.length > 16
                || fn.requires_exprs.length > 0)
                return false;
            if (fn.return_type == ValaType.ARRAY || fn.return_type == ValaType.CLASS)
                return false;
            if (fn.return_type != ValaType.VOID && !is_supported_type (program, fn.return_type, fn.return_type_name))
                return false;
            if (fn.owner_class != "") {
                unowned var ocd = program.find_class (fn.owner_class);
                if (ocd == null || ocd.is_compact) return false;
            }
            for (int i = 0; i < fn.params.length; i++) {
                var p = fn.params[i];
                if (p.is_ref || p.is_out || !is_supported_type (program, p.param_type, p.type_name))
                    return false;
            }
            var sv_names = var_names;
            var sv_vregs = var_vregs;
            var sv_types = var_types;
            var sv_tnames = var_tnames;
            string sv_owner = cur_owner_class;
            int sv_depth = check_block_depth;

            var_names = new GenericArray<string> ();
            var_vregs = new GenericArray<int> ();
            var_types = new GenericArray<ValaType> ();
            var_tnames = new GenericArray<string> ();
            for (int i = 0; i < fn.params.length; i++) {
                var p = fn.params[i];
                var_names.add (p.name);
                var_vregs.add (0);
                var_types.add (p.param_type);
                var_tnames.add (p.type_name);
            }
            cur_owner_class = fn.owner_class;
            check_block_depth = 0;

            bool ok = true;
            for (int i = 0; i < fn.body.length; i++) {
                if (!check_stmt_supported (fn.body[i]) || !stmt_safe_for_inline (fn.body[i], fn.name)) {
                    ok = false;
                    break;
                }
            }

            var_names = sv_names;
            var_vregs = sv_vregs;
            var_types = sv_types;
            var_tnames = sv_tnames;
            cur_owner_class = sv_owner;
            check_block_depth = sv_depth;
            return ok;
        }

        private void inline_function_body (Function? fn, GenericArray<int> arg_vregs, int ret_dst) {
            if (fn == null) return;
            int ret_bb = new_bb ();
            var sv_names = var_names;
            var sv_vregs = var_vregs;
            var sv_types = var_types;
            var sv_tnames = var_tnames;
            string sv_fn = cur_fn_name;
            string sv_owner = cur_owner_class;
            int sv_ret_bb = inline_ret_bb;
            int sv_ret_dst = inline_ret_dst;
            var sv_brk = break_bbs;
            var sv_cont = continue_bbs;

            var_names = new GenericArray<string> ();
            var_vregs = new GenericArray<int> ();
            var_types = new GenericArray<ValaType> ();
            var_tnames = new GenericArray<string> ();
            for (int i = 0; i < fn.params.length; i++) {
                var p = fn.params[i];
                var_names.add (p.name);
                var_types.add (p.param_type);
                var_tnames.add (p.type_name);
                if (p.param_type == ValaType.INT || p.param_type == ValaType.BOOL) {
                    bool pu32 = (p.param_type == ValaType.INT)
                        && (p.type_name == "uint32" || p.type_name == "uint");
                    int pv = new_vreg (false, is_unsigned_name (p.type_name), pu32);
                    emit_narrow_or_mov (pv, arg_vregs[i], p.type_name);
                    var_vregs.add (pv);
                } else {
                    var_vregs.add (arg_vregs[i]);
                }
            }
            cur_fn_name = fn.name;
            cur_owner_class = fn.owner_class;
            inline_ret_bb = ret_bb;
            inline_ret_dst = ret_dst;
            break_bbs = new GenericArray<int> ();
            continue_bbs = new GenericArray<int> ();

            for (int i = 0; i < fn.body.length; i++)
                lower_stmt (fn.body[i]);
            if (!bb_ends_with_term (cur_bb)) {
                if (fn.return_type != ValaType.VOID)
                    emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = ret_dst, imm = 0 });
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = ret_bb });
                blocks[cur_bb].succs.add (ret_bb);
            }
            cur_bb = ret_bb;

            var_names = sv_names;
            var_vregs = sv_vregs;
            var_types = sv_types;
            var_tnames = sv_tnames;
            cur_fn_name = sv_fn;
            cur_owner_class = sv_owner;
            inline_ret_bb = sv_ret_bb;
            inline_ret_dst = sv_ret_dst;
            break_bbs = sv_brk;
            continue_bbs = sv_cont;
        }

        private unowned ClassDecl? find_speculative_target (ClassDecl base_cd, int vtable_slot) {
            int fallback_idx = -1;
            for (int ci = 0; ci < program.classes.length; ci++) {
                unowned var cd = program.classes[ci];
                if (cd.is_generic_template || cd.is_abstract || cd.is_compact
                    || cd.vtable_rodata_offset < 0
                    || vtable_slot >= cd.vtable_impl_symbols.length
                    || cd.vtable_impl_symbols[vtable_slot] == "")
                    continue;
                if (cd == base_cd) {
                    fallback_idx = ci;
                    continue;
                }
                // Check if cd inherits from base_cd
                unowned ClassDecl? cur = cd;
                bool is_sub = false;
                while (cur != null && cur.base_name != "") {
                    if (cur.base_name == base_cd.name) { is_sub = true; break; }
                    cur = program.find_class (cur.base_name);
                }
                if (is_sub) {
                    unowned var m = program.find (cd.vtable_impl_symbols[vtable_slot]);
                    if (can_inline_callee (m))
                        return cd;
                }
            }
            if (fallback_idx >= 0) {
                unowned var fb = program.classes[fallback_idx];
                unowned var fm = program.find (fb.vtable_impl_symbols[vtable_slot]);
                if (can_inline_callee (fm))
                    return fb;
            }
            return null;
        }

        private void cha_scan_expr (Expr? e) {
            if (!cha_valid || e == null) return;
            if (e is IntLiteral || e is BoolLiteral || e is FloatLiteral
                || e is StringLiteral || e is NullLiteral || e is VarRef)
                return;
            if (e is ClassNewExpr) {
                var cn = (ClassNewExpr) e;
                bool seen = false;
                for (int i = 0; i < cha_instantiated.length; i++) {
                    if (cha_instantiated[i] == cn.class_name) { seen = true; break; }
                }
                if (!seen) cha_instantiated.add (cn.class_name);
                for (int i = 0; i < cn.args.length; i++)
                    cha_scan_expr (cn.args[i]);
                return;
            }
            if (e is UnaryExpr) { cha_scan_expr (((UnaryExpr) e).operand); return; }
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                cha_scan_expr (b.left); cha_scan_expr (b.right);
                return;
            }
            if (e is TernaryExpr) {
                var te = (TernaryExpr) e;
                cha_scan_expr (te.condition); cha_scan_expr (te.then_expr); cha_scan_expr (te.else_expr);
                return;
            }
            if (e is TypeCheckExpr) { cha_scan_expr (((TypeCheckExpr) e).operand); return; }
            if (e is IncDecExpr) { cha_scan_expr (((IncDecExpr) e).target); return; }
            if (e is MemberAccessExpr) { cha_scan_expr (((MemberAccessExpr) e).target); return; }
            if (e is IndexExpr) {
                var ix = (IndexExpr) e;
                cha_scan_expr (ix.target); cha_scan_expr (ix.index);
                return;
            }
            if (e is ArrayNewExpr) { cha_scan_expr (((ArrayNewExpr) e).length_expr); return; }
            if (e is CallExpr) {
                var c = (CallExpr) e;
                for (int i = 0; i < c.args.length; i++) cha_scan_expr (c.args[i]);
                return;
            }
            if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                cha_scan_expr (mc.target);
                for (int i = 0; i < mc.args.length; i++) cha_scan_expr (mc.args[i]);
                return;
            }
            if (e is TemplateExpr) {
                var tp = (TemplateExpr) e;
                for (int i = 0; i < tp.parts.length; i++) cha_scan_expr (tp.parts[i]);
                return;
            }
            cha_valid = false;
        }

        private void cha_scan_stmt (Statement? s) {
            if (!cha_valid || s == null) return;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                for (int i = 0; i < blk.statements.length; i++) cha_scan_stmt (blk.statements[i]);
                return;
            }
            if (s is VarDeclStatement) { cha_scan_expr (((VarDeclStatement) s).init); return; }
            if (s is AssignStatement) { cha_scan_expr (((AssignStatement) s).value); return; }
            if (s is FieldAssignStatement) {
                var fa = (FieldAssignStatement) s;
                cha_scan_expr (fa.target); cha_scan_expr (fa.value);
                return;
            }
            if (s is IndexAssignStatement) {
                var ia = (IndexAssignStatement) s;
                cha_scan_expr (ia.target); cha_scan_expr (ia.index); cha_scan_expr (ia.value);
                return;
            }
            if (s is ReturnStatement) { cha_scan_expr (((ReturnStatement) s).value); return; }
            if (s is ExprStatement) { cha_scan_expr (((ExprStatement) s).expr); return; }
            if (s is PrintStatement) { cha_scan_expr (((PrintStatement) s).value); return; }
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                cha_scan_expr (ifs.condition);
                cha_scan_stmt (ifs.then_body);
                cha_scan_stmt (ifs.else_body);
                return;
            }
            if (s is WhileStatement) {
                var ws = (WhileStatement) s;
                cha_scan_expr (ws.condition); cha_scan_stmt (ws.body);
                return;
            }
            if (s is DoWhileStatement) {
                var dw = (DoWhileStatement) s;
                cha_scan_expr (dw.condition); cha_scan_stmt (dw.body);
                return;
            }
            if (s is ForStatement) {
                var fs = (ForStatement) s;
                cha_scan_stmt (fs.init); cha_scan_expr (fs.condition);
                cha_scan_stmt (fs.step); cha_scan_stmt (fs.body);
                return;
            }
            if (s is BreakStatement || s is ContinueStatement) return;
            cha_valid = false;
        }

        private void ensure_cha_computed () {
            if (cha_computed) return;
            cha_computed = true;
            if (abi_stable_classes) {
                cha_valid = false;
                return;
            }
            cha_valid = true;
            for (int gi = 0; gi < program.globals.length && cha_valid; gi++)
                cha_scan_expr (program.globals[gi].init_expr);
            for (int fi = 0; fi < program.functions.length && cha_valid; fi++) {
                unowned var fn = program.functions[fi];
                if (fn.body != null) {
                    for (int si = 0; si < fn.body.length && cha_valid; si++)
                        cha_scan_stmt (fn.body[si]);
                }
            }
        }

        private bool is_cha_instantiated (string cname) {
            for (int i = 0; i < cha_instantiated.length; i++) {
                if (cha_instantiated[i] == cname) return true;
            }
            return false;
        }

        private unowned Function? find_cha_monomorphic_target (ClassDecl base_cd, int vtable_slot) {
            ensure_cha_computed ();
            if (!cha_valid || vtable_slot < 0) return null;
            int count = 0;
            int mono_idx = -1;
            for (int ci = 0; ci < program.classes.length; ci++) {
                unowned var cd = program.classes[ci];
                if (cd.is_generic_template || cd.is_abstract || cd.is_compact) continue;
                bool in_sub = (cd == base_cd);
                if (!in_sub) {
                    unowned ClassDecl? cur = cd;
                    while (cur != null && cur.base_name != "") {
                        if (cur.base_name == base_cd.name) { in_sub = true; break; }
                        cur = program.find_class (cur.base_name);
                    }
                }
                if (!in_sub) continue;
                if (is_cha_instantiated (cd.name)) {
                    count++;
                    mono_idx = ci;
                    if (count > 1) return null;
                }
            }
            if (count != 1 || mono_idx < 0) return null;
            unowned var mcd = program.classes[mono_idx];
            if (vtable_slot >= mcd.vtable_impl_symbols.length
                || mcd.vtable_impl_symbols[vtable_slot] == "")
                return null;
            return program.find (mcd.vtable_impl_symbols[vtable_slot]);
        }

        private bool expr_has_arr_new (Expr? e) {
            if (e == null) return false;
            if (e is ArrayNewExpr) return true;
            if (e is UnaryExpr) return expr_has_arr_new (((UnaryExpr) e).operand);
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                return expr_has_arr_new (b.left) || expr_has_arr_new (b.right);
            }
            if (e is TypeCheckExpr) return expr_has_arr_new (((TypeCheckExpr) e).operand);
            if (e is CallExpr) {
                var c = (CallExpr) e;
                for (int i = 0; i < c.args.length; i++) {
                    if (expr_has_arr_new (c.args[i])) return true;
                }
            } else if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                if (expr_has_arr_new (mc.target)) return true;
                for (int i = 0; i < mc.args.length; i++) {
                    if (expr_has_arr_new (mc.args[i])) return true;
                }
            }
            return false;
        }

        private bool stmt_has_arr_new (Statement? s) {
            if (s == null) return false;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                for (int i = 0; i < blk.statements.length; i++) {
                    if (stmt_has_arr_new (blk.statements[i])) return true;
                }
                return false;
            }
            if (s is VarDeclStatement) return expr_has_arr_new (((VarDeclStatement) s).init);
            if (s is AssignStatement) return expr_has_arr_new (((AssignStatement) s).value);
            if (s is FieldAssignStatement) return expr_has_arr_new (((FieldAssignStatement) s).value);
            if (s is ReturnStatement) return expr_has_arr_new (((ReturnStatement) s).value);
            if (s is ExprStatement) return expr_has_arr_new (((ExprStatement) s).expr);
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                return stmt_has_arr_new (ifs.then_body) || stmt_has_arr_new (ifs.else_body);
            }
            if (s is WhileStatement) return stmt_has_arr_new (((WhileStatement) s).body);
            if (s is DoWhileStatement) return stmt_has_arr_new (((DoWhileStatement) s).body);
            if (s is ForStatement) {
                var fs = (ForStatement) s;
                return stmt_has_arr_new (fs.init) || stmt_has_arr_new (fs.body);
            }
            return false;
        }

        private bool find_unswitch_in_expr (Expr? e, out string uvar, out int uslot,
                                            out string uimpl, out int uvoff) {
            uvar = ""; uslot = -1; uimpl = ""; uvoff = -1;
            if (e == null) return false;
            if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                if (mc.target is VarRef) {
                    string tname = ((VarRef) mc.target).name;
                    int vi = lookup_var (tname);
                    if (vi >= 0 && var_types[vi] == ValaType.CLASS) {
                        unowned var cd = program.find_class (var_tnames[vi]);
                        unowned var m = find_class_method (cd, mc.method_name);
                        if (cd != null && m != null && !can_devirtualize_method (m, cd)
                            && m.vtable_slot >= 0
                            && find_cha_monomorphic_target (cd, m.vtable_slot) == null) {
                            unowned var cand = find_speculative_target (cd, m.vtable_slot);
                            if (cand != null) {
                                uvar = tname;
                                uslot = m.vtable_slot;
                                uimpl = cand.vtable_impl_symbols[m.vtable_slot];
                                uvoff = cand.vtable_rodata_offset;
                                return true;
                            }
                        }
                    }
                }
                for (int i = 0; i < mc.args.length; i++) {
                    if (find_unswitch_in_expr (mc.args[i], out uvar, out uslot, out uimpl, out uvoff))
                        return true;
                }
                return false;
            }
            if (e is UnaryExpr)
                return find_unswitch_in_expr (((UnaryExpr) e).operand, out uvar, out uslot, out uimpl, out uvoff);
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                return find_unswitch_in_expr (b.left, out uvar, out uslot, out uimpl, out uvoff)
                    || find_unswitch_in_expr (b.right, out uvar, out uslot, out uimpl, out uvoff);
            }
            if (e is CallExpr) {
                var c = (CallExpr) e;
                for (int i = 0; i < c.args.length; i++) {
                    if (find_unswitch_in_expr (c.args[i], out uvar, out uslot, out uimpl, out uvoff))
                        return true;
                }
            }
            return false;
        }

        private bool find_unswitch_in_stmt (Statement? s, out string uvar, out int uslot,
                                            out string uimpl, out int uvoff) {
            uvar = ""; uslot = -1; uimpl = ""; uvoff = -1;
            if (s == null) return false;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                for (int i = 0; i < blk.statements.length; i++) {
                    if (find_unswitch_in_stmt (blk.statements[i], out uvar, out uslot, out uimpl, out uvoff))
                        return true;
                }
                return false;
            }
            if (s is VarDeclStatement)
                return find_unswitch_in_expr (((VarDeclStatement) s).init, out uvar, out uslot, out uimpl, out uvoff);
            if (s is AssignStatement)
                return find_unswitch_in_expr (((AssignStatement) s).value, out uvar, out uslot, out uimpl, out uvoff);
            if (s is FieldAssignStatement)
                return find_unswitch_in_expr (((FieldAssignStatement) s).value, out uvar, out uslot, out uimpl, out uvoff);
            if (s is ReturnStatement)
                return find_unswitch_in_expr (((ReturnStatement) s).value, out uvar, out uslot, out uimpl, out uvoff);
            if (s is ExprStatement)
                return find_unswitch_in_expr (((ExprStatement) s).expr, out uvar, out uslot, out uimpl, out uvoff);
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                return find_unswitch_in_expr (ifs.condition, out uvar, out uslot, out uimpl, out uvoff)
                    || find_unswitch_in_stmt (ifs.then_body, out uvar, out uslot, out uimpl, out uvoff)
                    || find_unswitch_in_stmt (ifs.else_body, out uvar, out uslot, out uimpl, out uvoff);
            }
            return false;
        }

        private bool try_lower_unswitched_loop (Statement loop_stmt, Statement? body) {
            if (in_unswitch || inline_depth > 0 || stmt_has_arr_new (loop_stmt))
                return false;
            string uvar = "";
            int uslot = -1;
            string uimpl = "";
            int uvoff = -1;
            if (!find_unswitch_in_stmt (body, out uvar, out uslot, out uimpl, out uvoff))
                return false;
            int vi = lookup_var (uvar);
            if (vi < 0) return false;
            int tv = var_vregs[vi];
            int bb_fast = new_bb ();
            int bb_slow = new_bb ();
            int bb_join = new_bb ();
            emit_ir (new IRInst () {
                op = IROp.VPTR_CMP_JMP_FALSE, lhs = tv, imm = uvoff,
                target_bb = bb_slow, bounds_check = (uvar != "this")
            });
            blocks[cur_bb].succs.add (bb_fast);
            blocks[cur_bb].succs.add (bb_slow);

            in_unswitch = true;
            cur_bb = bb_fast;
            unswitch_var = uvar;
            unswitch_slot = uslot;
            unswitch_impl = uimpl;
            lower_stmt (loop_stmt);
            unswitch_var = "";
            unswitch_slot = -1;
            unswitch_impl = "";
            if (!bb_ends_with_term (cur_bb)) {
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                blocks[cur_bb].succs.add (bb_join);
            }

            cur_bb = bb_slow;
            lower_stmt (loop_stmt);
            if (!bb_ends_with_term (cur_bb)) {
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                blocks[cur_bb].succs.add (bb_join);
            }
            in_unswitch = false;
            cur_bb = bb_join;
            return true;
        }

        private static bool is_unsigned_name (string tn) {
            return tn == "uint" || tn == "uint64" || tn == "ulong" || tn == "uint32"
                || tn == "uint16" || tn == "ushort" || tn == "uint8" || tn == "uchar";
        }

        private static string narrow_sop_for (string tn) {
            if (tn == "uint8" || tn == "uchar") return "zext8";
            if (tn == "int8" || tn == "char") return "sext8";
            if (tn == "uint16" || tn == "ushort") return "zext16";
            if (tn == "int16" || tn == "short") return "sext16";
            if (tn == "uint32" || tn == "uint") return "zext32";
            if (tn == "int32") return "sext32";
            return "";
        }

        private void emit_narrow_or_mov (int dst_v, int src_v, string tn) {
            string sop = narrow_sop_for (tn);
            if (sop == "zext32" && vreg_is_u32[src_v])
                emit_ir (new IRInst () { op = IROp.MOV, dst = dst_v, lhs = src_v });
            else if (sop != "")
                emit_ir (new IRInst () { op = IROp.UNARY, dst = dst_v, sop = sop, lhs = src_v });
            else
                emit_ir (new IRInst () { op = IROp.MOV, dst = dst_v, lhs = src_v });
        }

        private static bool eval_const_int (Expr? e, out int64 val) {
            val = 0;
            if (e == null) return false;
            if (e is IntLiteral) {
                val = ((IntLiteral) e).value;
                return true;
            }
            if (e is TypeCheckExpr) {
                var tc = (TypeCheckExpr) e;
                if (tc.op != "cast" || tc.target_type != ValaType.INT)
                    return false;
                int64 v = 0;
                if (!eval_const_int (tc.operand, out v))
                    return false;
                string tn = tc.target_type_name;
                if (tn == "uint8" || tn == "uchar") val = (int64) ((uint8) v);
                else if (tn == "int8" || tn == "char") val = (int64) ((int8) v);
                else if (tn == "uint16" || tn == "ushort") val = (int64) ((uint16) v);
                else if (tn == "int16" || tn == "short") val = (int64) ((int16) v);
                else if (tn == "uint32" || tn == "uint") val = (int64) ((uint32) v);
                else if (tn == "int32") val = (int64) ((int32) v);
                else val = v;
                return true;
            }
            if (e is UnaryExpr) {
                var u = (UnaryExpr) e;
                int64 v = 0;
                if (!eval_const_int (u.operand, out v)) return false;
                if (u.op == "-") { val = -v; return true; }
                if (u.op == "+") { val = v; return true; }
                if (u.op == "~") { val = ~v; return true; }
                return false;
            }
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                int64 lv = 0, rv = 0;
                if (!eval_const_int (b.left, out lv) || !eval_const_int (b.right, out rv))
                    return false;
                if (b.op == "+") { val = lv + rv; return true; }
                if (b.op == "-") { val = lv - rv; return true; }
                if (b.op == "*") { val = lv * rv; return true; }
                if (b.op == "&") { val = lv & rv; return true; }
                if (b.op == "|") { val = lv | rv; return true; }
                if (b.op == "^") { val = lv ^ rv; return true; }
                if (b.op == "<<" && rv >= 0 && rv < 64) { val = lv << rv; return true; }
                if (b.op == ">>" && rv >= 0 && rv < 64) { val = lv >> rv; return true; }
                return false;
            }
            return false;
        }

        private static int pow2_exponent (int64 v) {
            if (v <= 0) return -1;
            int k = 0;
            while ((v & 1) == 0) {
                v >>= 1;
                k++;
            }
            return (v == 1) ? k : -1;
        }

        // Recursion budget: a tree deeper than this falls back to the generic
        // AST codegen, which has its own depth guard.
        private const int MAX_EXPR_DEPTH = 600;
        private int check_depth = 0;

        private bool check_expr_supported (Expr? e) {
            if (check_depth >= MAX_EXPR_DEPTH)
                return false;
            check_depth++;
            try {
                return check_expr_supported_node (e);
            } finally {
                check_depth--;
            }
        }

        private static bool expr_has_owned_alloc (Expr? e) {
            if (e == null) return false;
            if (e is ArrayNewExpr || e is ClassNewExpr) return true;
            if (e is UnaryExpr) return expr_has_owned_alloc (((UnaryExpr) e).operand);
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                return expr_has_owned_alloc (b.left) || expr_has_owned_alloc (b.right);
            }
            if (e is TernaryExpr) {
                var t = (TernaryExpr) e;
                return expr_has_owned_alloc (t.condition)
                    || expr_has_owned_alloc (t.then_expr)
                    || expr_has_owned_alloc (t.else_expr);
            }
            if (e is CoalesceExpr) {
                var c = (CoalesceExpr) e;
                return expr_has_owned_alloc (c.left) || expr_has_owned_alloc (c.right);
            }
            if (e is TypeCheckExpr) return expr_has_owned_alloc (((TypeCheckExpr) e).operand);
            if (e is CallExpr || e is MethodCallExpr) return true;
            return false;
        }

        private bool class_new_supported (ClassNewExpr cn) {
            if (!program_uses_heap || cn.class_name == "Mutex" || cn.class_name.has_prefix ("Channel__"))
                return false;
            if (cn.ctor_name != "" || cn.init_names.length > 0 || cn.args.length > 5)
                return false;
            unowned var cd = program.find_class (cn.class_name);
            if (cd == null || cd.is_compact || cd.is_abstract || cd.vtable_rodata_offset < 0 || cd.needs_finalizer)
                return false;
            bool slots_ok = false;
            class_total_field_slots (cd, out slots_ok);
            if (!slots_ok) return false;
            unowned Function? ctor_fn = cd.ctor;
            if (ctor_fn != null) {
                if (ctor_fn.is_async || ctor_fn.can_throw || ctor_fn.is_varargs)
                    return false;
                if (ctor_fn.params.length != 1 + cn.args.length)
                    return false;
                for (int i = 0; i < cn.args.length; i++) {
                    var p = ctor_fn.params[1 + i];
                    if (p.is_ref || p.is_out || !is_supported_type (program, p.param_type, p.type_name))
                        return false;
                }
            } else if (cn.args.length > 0) {
                return false;
            }
            for (int i = 0; i < cn.args.length; i++) {
                if (!check_expr_supported (cn.args[i]))
                    return false;
            }
            return true;
        }

        private bool check_expr_supported_node (Expr? e) {
            if (e == null) return true;
            if (e is IntLiteral || e is FloatLiteral || e is BoolLiteral || e is NullLiteral) return true;
            if (e is VarRef) {
                var vr = (VarRef) e;
                if (vr.target_del_type != "") return false;
                if (lookup_var (vr.name) >= 0) return true;
                if (cur_owner_class != "") {
                    unowned var ocd = program.find_class (cur_owner_class);
                    if (ocd != null) {
                        ClassField? fld = null;
                        if (class_field_offset_bytes (ocd, vr.name, out fld) >= 0
                            && fld != null && is_scalar_field (fld))
                            return true;
                    }
                }
                if (lookup_scalar_global (vr.name) >= 0) return true;
                return false;
            }
            if (e is UnaryExpr) {
                var u = (UnaryExpr) e;
                return (u.op == "-" || u.op == "~" || u.op == "!") && check_expr_supported (u.operand);
            }
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                if (b.op == "&&" || b.op == "||")
                    return check_expr_supported (b.left) && check_expr_supported (b.right);
                return check_expr_supported (b.left) && check_expr_supported (b.right);
            }
            if (e is IndexExpr) {
                var ix = (IndexExpr) e;
                if (!(ix.target is VarRef)) return false;
                int vi = lookup_var (((VarRef) ix.target).name);
                if (vi < 0 || var_types[vi] != ValaType.ARRAY) return false;
                return check_expr_supported (ix.index);
            }
            if (e is MemberAccessExpr) {
                var ma = (MemberAccessExpr) e;
                if (ma.member == "length" && ma.target is VarRef) {
                    int vi = lookup_var (((VarRef) ma.target).name);
                    if (vi >= 0 && var_types[vi] == ValaType.ARRAY) return true;
                }
                if (ma.target is VarRef) {
                    int vi = lookup_var (((VarRef) ma.target).name);
                    if (vi >= 0 && var_types[vi] == ValaType.CLASS) {
                        unowned var cd = program.find_class (var_tnames[vi]);
                        if (cd != null && !cd.is_compact) {
                            ClassField? fld = null;
                            if (class_field_offset_bytes (cd, ma.member, out fld) >= 0
                                && fld != null && is_scalar_field (fld))
                                return true;
                        }
                    }
                }
                return false;
            }
            if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                if (mc.is_base_call || mc.args.length > 5 || !(mc.target is VarRef)) return false;
                int vi = lookup_var (((VarRef) mc.target).name);
                if (vi < 0 || var_types[vi] != ValaType.CLASS) return false;
                unowned var cd = program.find_class (var_tnames[vi]);
                if (cd == null || cd.is_compact) return false;
                unowned var m = find_class_method (cd, mc.method_name);
                if (m == null || m.is_static || m.is_async || m.can_throw || m.is_varargs
                    || m.is_ctor || m.is_dtor)
                    return false;
                if (m.params.length != 1 + mc.args.length) return false;
                if (m.return_type != ValaType.VOID && !is_supported_type (program, m.return_type, m.return_type_name))
                    return false;
                for (int i = 0; i < mc.args.length; i++) {
                    var p = m.params[1 + i];
                    if (p.is_ref || p.is_out || !is_supported_type (program, p.param_type, p.type_name))
                        return false;
                    if (!check_expr_supported (mc.args[i])) return false;
                }
                return true;
            }
            if (e is CallExpr) {
                var c = (CallExpr) e;
                if (c.args.length > 6) return false;
                unowned var fn = program.find (c.callee);
                if (fn == null || fn.is_async || fn.can_throw || fn.is_varargs) return false;
                if (fn.params.length != c.args.length) return false;
                if (fn.return_type != ValaType.VOID && !is_supported_type (program, fn.return_type, fn.return_type_name))
                    return false;
                for (int i = 0; i < fn.params.length; i++) {
                    if (fn.params[i].is_ref || fn.params[i].is_out
                        || !is_supported_type (program, fn.params[i].param_type, fn.params[i].type_name))
                        return false;
                    if (!check_expr_supported (c.args[i])) return false;
                }
                return true;
            }
            if (e is ArrayNewExpr) {
                var an = (ArrayNewExpr) e;
                return (an.elem_type == ValaType.INT || an.elem_type == ValaType.FLOAT || an.elem_type == ValaType.DOUBLE)
                    && check_expr_supported (an.length_expr);
            }
            if (e is IncDecExpr) {
                var inc = (IncDecExpr) e;
                if (!(inc.target is VarRef)) return false;
                int vi = lookup_var (((VarRef) inc.target).name);
                return vi >= 0 && var_types[vi] == ValaType.INT;
            }
            if (e is TypeCheckExpr) {
                var tc = (TypeCheckExpr) e;
                return tc.op == "cast"
                    && (tc.target_type == ValaType.INT || tc.target_type == ValaType.BOOL
                        || tc.target_type == ValaType.FLOAT || tc.target_type == ValaType.DOUBLE)
                    && is_supported_type (program, tc.target_type, tc.target_type_name)
                    && check_expr_supported (tc.operand);
            }
            if (e is TernaryExpr) {
                var te = (TernaryExpr) e;
                return check_expr_supported (te.condition)
                    && check_expr_supported (te.then_expr)
                    && check_expr_supported (te.else_expr)
                    && !expr_has_owned_alloc (te.then_expr)
                    && !expr_has_owned_alloc (te.else_expr);
            }
            if (e is CoalesceExpr) {
                var ce = (CoalesceExpr) e;
                return check_expr_supported (ce.left)
                    && check_expr_supported (ce.right)
                    && !expr_has_owned_alloc (ce.left)
                    && !expr_has_owned_alloc (ce.right);
            }
            if (e is ClassNewExpr) {
                return class_new_supported ((ClassNewExpr) e);
            }
            return false;
        }

        private bool check_stmt_supported (Statement? s) {
            if (s == null) return true;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                int mark = var_names.length;
                check_block_depth++;
                bool ok = true;
                for (int i = 0; i < blk.statements.length; i++) {
                    if (!check_stmt_supported (blk.statements[i])) { ok = false; break; }
                }
                check_block_depth--;
                var_names.length = mark;
                var_vregs.length = mark;
                var_types.length = mark;
                var_tnames.length = mark;
                return ok;
            }
            if (s is VarDeclStatement) {
                var d = (VarDeclStatement) s;
                if (d.is_weak) return false;
                if (!d.infer_type && !is_supported_type (program, d.decl_type, d.decl_type_name)) return false;
                if (d.init != null && !check_expr_supported (d.init)) return false;
                ValaType vt = d.decl_type;
                string tn = d.decl_type_name;
                if (d.infer_type) {
                    if (d.init == null) return false;
                    if (d.init is ArrayNewExpr) {
                        var ane = (ArrayNewExpr) d.init;
                        vt = ValaType.ARRAY;
                        tn = ane.elem_type_name;
                    } else if (d.init is ClassNewExpr) {
                        var cn = (ClassNewExpr) d.init;
                        vt = ValaType.CLASS;
                        tn = cn.class_name;
                    } else if (d.init is BoolLiteral) { vt = ValaType.BOOL; tn = "bool"; }
                    else if (d.init is FloatLiteral) {
                        bool f32 = ((FloatLiteral) d.init).is_float32;
                        vt = f32 ? ValaType.FLOAT : ValaType.DOUBLE;
                        tn = f32 ? "float" : "double";
                    } else if (d.init is VarRef) {
                        int svi = lookup_var (((VarRef) d.init).name);
                        if (svi >= 0) { vt = var_types[svi]; tn = var_tnames[svi]; }
                        else { vt = ValaType.INT; tn = "int64"; }
                    } else if (d.init is CallExpr) {
                        unowned var cf = program.find (((CallExpr) d.init).callee);
                        if (cf != null && cf.return_type == ValaType.CLASS) {
                            vt = ValaType.CLASS; tn = cf.return_type_name;
                        } else if (cf != null && cf.return_type == ValaType.ARRAY) {
                            vt = ValaType.ARRAY; tn = cf.return_type_name;
                        } else if (cf != null && cf.return_type == ValaType.BOOL) {
                            vt = ValaType.BOOL; tn = "bool";
                        } else if (cf != null && cf.return_type == ValaType.FLOAT) {
                            vt = ValaType.FLOAT; tn = "float";
                        } else if (cf != null && cf.return_type == ValaType.DOUBLE) {
                            vt = ValaType.DOUBLE; tn = "double";
                        } else if (cf != null && cf.return_type == ValaType.INT) {
                            vt = ValaType.INT; tn = cf.return_type_name;
                        } else {
                            vt = ValaType.INT; tn = "int64";
                        }
                    } else if (d.init is MethodCallExpr) {
                        var mc = (MethodCallExpr) d.init;
                        int mvi = lookup_var (((VarRef) mc.target).name);
                        unowned var mcd = program.find_class (var_tnames[mvi]);
                        unowned var mf = find_class_method (mcd, mc.method_name);
                        if (mf != null && mf.return_type == ValaType.CLASS) {
                            vt = ValaType.CLASS; tn = mf.return_type_name;
                        } else if (mf != null && mf.return_type == ValaType.ARRAY) {
                            vt = ValaType.ARRAY; tn = mf.return_type_name;
                        } else {
                            vt = ValaType.INT; tn = "int64";
                        }
                    } else { vt = ValaType.INT; tn = "int64"; }
                }
                if (d.is_unowned && (vt == ValaType.ARRAY || vt == ValaType.CLASS)) {
                    if (d.init != null && !(d.init is VarRef))
                        return false;
                }
                // An owned array local owns one reference released in the epilogue,
                // so aliasing another array requires `unowned`.
                if (!d.is_unowned && vt == ValaType.ARRAY && d.init is VarRef) {
                    int si = lookup_var (((VarRef) d.init).name);
                    if (si >= 0 && var_types[si] == ValaType.ARRAY)
                        return false;
                }
                // Owned class locals must live at function top-level (never in
                // loops/conditional blocks) and only take a fresh owned ref
                // from a CallExpr/MethodCallExpr so epilogue unref is 1-to-1.
                if (!d.is_unowned && vt == ValaType.CLASS) {
                    if (!program_uses_heap || check_block_depth > 0) return false;
                    if (d.init != null && !(d.init is CallExpr) && !(d.init is MethodCallExpr) && !(d.init is ClassNewExpr))
                        return false;
                }
                var_names.add (d.name);
                var_vregs.add (0);
                var_types.add (vt);
                var_tnames.add (tn);
                return true;
            }
            if (s is AssignStatement) {
                var a = (AssignStatement) s;
                int vi = lookup_var (a.name);
                if (vi < 0) {
                    if (cur_owner_class != "") {
                        unowned var ocd = program.find_class (cur_owner_class);
                        if (ocd != null) {
                            ClassField? fld = null;
                            if (class_field_offset_bytes (ocd, a.name, out fld) >= 0
                                && fld != null && is_scalar_field (fld))
                                return check_expr_supported (a.value);
                        }
                    }
                    if (lookup_scalar_global (a.name) >= 0)
                        return check_expr_supported (a.value);
                    return false;
                }
                // Assigning an array/class would have to release the old reference
                // and take one on the new value; the AST backend does that.
                if (var_types[vi] == ValaType.ARRAY || var_types[vi] == ValaType.CLASS) return false;
                return check_expr_supported (a.value);
            }
            if (s is FieldAssignStatement) {
                var fa = (FieldAssignStatement) s;
                if (fa.op != "=" && fa.op != "+=" && fa.op != "-=") return false;
                if (!(fa.target is VarRef)) return false;
                int vi = lookup_var (((VarRef) fa.target).name);
                if (vi < 0 || var_types[vi] != ValaType.CLASS) return false;
                unowned var cd = program.find_class (var_tnames[vi]);
                if (cd == null || cd.is_compact) return false;
                ClassField? fld = null;
                if (class_field_offset_bytes (cd, fa.field_name, out fld) < 0
                    || fld == null || !is_scalar_field (fld))
                    return false;
                return check_expr_supported (fa.value);
            }
            if (s is IndexAssignStatement) {
                var ia = (IndexAssignStatement) s;
                if (ia.op != "=" && ia.op != "+=" && ia.op != "-=") return false;
                if (!(ia.target is VarRef)) return false;
                int vi = lookup_var (((VarRef) ia.target).name);
                if (vi < 0 || var_types[vi] != ValaType.ARRAY) return false;
                return check_expr_supported (ia.index) && check_expr_supported (ia.value);
            }
            if (s is ReturnStatement) {
                var r = (ReturnStatement) s;
                return r.value == null || check_expr_supported (r.value);
            }
            if (s is ExprStatement) {
                return check_expr_supported (((ExprStatement) s).expr);
            }
            if (s is PrintStatement) {
                var p = (PrintStatement) s;
                if (p.value is StringLiteral) return true;
                if (p.value is TemplateExpr) {
                    var te = (TemplateExpr) p.value;
                    for (int i = 0; i < te.parts.length; i++) {
                        var pt = te.parts[i];
                        if (!(pt is StringLiteral) && (!check_expr_supported (pt) || expr_has_fp_cmp (pt))) return false;
                    }
                    return true;
                }
                return false;
            }
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                if (!check_expr_supported (ifs.condition)) return false;
                check_block_depth++;
                bool ok = check_stmt_supported (ifs.then_body) && check_stmt_supported (ifs.else_body);
                check_block_depth--;
                return ok;
            }
            if (s is WhileStatement) {
                var ws = (WhileStatement) s;
                if (!check_expr_supported (ws.condition)) return false;
                check_block_depth++;
                bool ok = check_stmt_supported (ws.body);
                check_block_depth--;
                return ok;
            }
            if (s is DoWhileStatement) {
                var dw = (DoWhileStatement) s;
                if (!check_expr_supported (dw.condition)) return false;
                check_block_depth++;
                bool ok = check_stmt_supported (dw.body);
                check_block_depth--;
                return ok;
            }
            if (s is ForStatement) {
                var fs = (ForStatement) s;
                int mark = var_names.length;
                check_block_depth++;
                bool ok = check_stmt_supported (fs.init)
                    && check_expr_supported (fs.condition)
                    && check_stmt_supported (fs.step);
                if (ok && fs.init is VarDeclStatement && fs.condition is BinaryExpr) {
                    var vd = (VarDeclStatement) fs.init;
                    var cb = (BinaryExpr) fs.condition;
                    string iv = vd.name;
                    IndexAssignStatement? ax_ia = null;
                    if (fs.body is IndexAssignStatement) {
                        ax_ia = (IndexAssignStatement) fs.body;
                    } else if (fs.body is BlockStatement) {
                        var blk = (BlockStatement) fs.body;
                        if (blk.statements.length == 1 && blk.statements[0] is IndexAssignStatement)
                            ax_ia = (IndexAssignStatement) blk.statements[0];
                    }
                    if (vd.init is IntLiteral && ((IntLiteral) vd.init).value == 0
                        && cb.op == "<" && cb.left is VarRef && ((VarRef) cb.left).name == iv
                        && bce_stmt_only_inc (fs.step, iv)
                        && ax_ia != null && (ax_ia.op == "+" || ax_ia.op == "+=") && ax_ia.target is VarRef
                        && ax_ia.value is BinaryExpr && ((BinaryExpr) ax_ia.value).op == "*") {
                        string dst_name = ((VarRef) ax_ia.target).name;
                        int di = lookup_var (dst_name);
                        var mul_e = (BinaryExpr) ax_ia.value;
                        Expr? sc_e = null;
                        IndexExpr? src_ix = null;
                        if (mul_e.left is VarRef && mul_e.right is IndexExpr) {
                            sc_e = mul_e.left; src_ix = (IndexExpr) mul_e.right;
                        } else if (mul_e.right is VarRef && mul_e.left is IndexExpr) {
                            sc_e = mul_e.right; src_ix = (IndexExpr) mul_e.left;
                        }
                        if (di >= 0 && var_types[di] == ValaType.ARRAY
                            && ElemLayout.kind (var_tnames[di]) == ElemLayout.I32
                            && sc_e != null && src_ix != null && src_ix.target is VarRef) {
                            string sc_name = ((VarRef) sc_e).name;
                            string src_name = ((VarRef) src_ix.target).name;
                            int sci = lookup_var (sc_name);
                            int si = lookup_var (src_name);
                            Expr? doff = null;
                            Expr? soff = null;
                            if (sci >= 0 && var_types[sci] == ValaType.INT && sc_name != iv
                                && si >= 0 && var_types[si] == ValaType.ARRAY && src_name != dst_name
                                && ElemLayout.kind (var_tnames[si]) == ElemLayout.I32
                                && match_idx_plus_var (ax_ia.index, iv, out doff)
                                && match_idx_plus_var (src_ix.index, iv, out soff)
                                && (doff == null || check_expr_supported (doff))
                                && (soff == null || check_expr_supported (soff))) {
                                check_block_depth--;
                                var_names.length = mark;
                                var_vregs.length = mark;
                                var_types.length = mark;
                                var_tnames.length = mark;
                                return true;
                            }
                        }
                    }
                }
                ok = ok && check_stmt_supported (fs.body);
                check_block_depth--;
                var_names.length = mark;
                var_vregs.length = mark;
                var_types.length = mark;
                var_tnames.length = mark;
                return ok;
            }
            if (s is SwitchStatement) {
                var sw = (SwitchStatement) s;
                if (!check_expr_supported (sw.target)) return false;
                for (int ci = 0; ci < sw.cases.length; ci++) {
                    var sc = sw.cases[ci];
                    for (int vi = 0; vi < sc.values.length; vi++) {
                        if (!check_expr_supported (sc.values[vi])) return false;
                    }
                    int mark = var_names.length;
                    check_block_depth++;
                    bool cok = true;
                    for (int bi = 0; bi < sc.body.length; bi++) {
                        if (!check_stmt_supported (sc.body[bi])) { cok = false; break; }
                    }
                    check_block_depth--;
                    var_names.length = mark;
                    var_vregs.length = mark;
                    var_types.length = mark;
                    var_tnames.length = mark;
                    if (!cok) return false;
                }
                if (sw.has_default) {
                    int mark = var_names.length;
                    check_block_depth++;
                    bool dok = true;
                    for (int bi = 0; bi < sw.default_body.length; bi++) {
                        if (!check_stmt_supported (sw.default_body[bi])) { dok = false; break; }
                    }
                    check_block_depth--;
                    var_names.length = mark;
                    var_vregs.length = mark;
                    var_types.length = mark;
                    var_tnames.length = mark;
                    if (!dok) return false;
                }
                return true;
            }
            if (s is ForeachStatement) {
                var fe = (ForeachStatement) s;
                if (fe.is_varargs_pack || !(fe.collection is VarRef)) return false;
                int ai = lookup_var (((VarRef) fe.collection).name);
                if (ai < 0 || var_types[ai] != ValaType.ARRAY) return false;
                if (!fe.infer_type && !is_supported_type (program, fe.elem_type, fe.elem_type_name))
                    return false;
                if (lookup_var (fe.var_name) >= 0) return false;
                ValaType et = fe.elem_type;
                string etn = fe.elem_type_name;
                if (fe.infer_type) {
                    et = ValaType.INT;
                    string atn = var_tnames[ai];
                    if (atn.has_suffix ("[]")) etn = atn.substring (0, atn.length - 2);
                    else if (atn != "") etn = atn;
                    else etn = "int64";
                }
                if (et != ValaType.INT && et != ValaType.BOOL) return false;
                int mark = var_names.length;
                check_block_depth++;
                var_names.add (fe.var_name);
                var_vregs.add (0);
                var_types.add (et);
                var_tnames.add (etn);
                bool ok = check_stmt_supported (fe.body);
                check_block_depth--;
                var_names.length = mark;
                var_vregs.length = mark;
                var_types.length = mark;
                var_tnames.length = mark;
                return ok;
            }
            if (s is BreakStatement || s is ContinueStatement) return true;
            return false;
        }

        private int try_lower_rotate_or (BinaryExpr b) {
            if (b.op != "|") return -1;
            if (!(b.left is BinaryExpr) || !(b.right is BinaryExpr)) return -1;
            var bl = (BinaryExpr) b.left;
            var br = (BinaryExpr) b.right;
            BinaryExpr? shl_e = null;
            BinaryExpr? shr_e = null;
            if (bl.op == "<<" && br.op == ">>") { shl_e = bl; shr_e = br; }
            else if (bl.op == ">>" && br.op == "<<") { shl_e = br; shr_e = bl; }
            else return -1;
            if (!(shl_e.left is VarRef) || !(shr_e.left is VarRef)) return -1;
            string vname = ((VarRef) shl_e.left).name;
            if (((VarRef) shr_e.left).name != vname) return -1;
            int vi = lookup_var (vname);
            if (vi < 0) return -1;
            string tn = var_tnames[vi];
            int width = 0;
            if (tn == "uint32" || tn == "uint") width = 32;
            else if (tn == "uint64" || tn == "ulong") width = 64;
            else return -1;
            int64 c1 = 0, c2 = 0;
            if (!eval_const_int (shl_e.right, out c1) || !eval_const_int (shr_e.right, out c2))
                return -1;
            if (c1 <= 0 || c2 <= 0 || c1 + c2 != width)
                return -1;
            int d = new_vreg (false, true, width == 32);
            emit_ir (new IRInst () {
                op = IROp.BIN_IMM,
                dst = d,
                sop = (width == 32) ? "rol32" : "rol64",
                lhs = var_vregs[vi],
                imm = c1,
                is_unsigned = true,
                is_32bit = (width == 32)
            });
            return d;
        }

        private int lower_inc_dec (IncDecExpr inc, bool need_result) {
            int vi = lookup_var (((VarRef) inc.target).name);
            mark_var_used (vi);
            int v = var_vregs[vi];
            string tn = var_tnames[vi];
            bool is_u32 = (tn == "uint32" || tn == "uint");
            string bop = (inc.op == "++") ? "+" : "-";
            int old_v = -1;
            if (need_result && !inc.is_prefix) {
                old_v = new_vreg (false, vreg_is_unsigned[v], is_u32);
                emit_ir (new IRInst () { op = IROp.MOV, dst = old_v, lhs = v });
            }
            int tmp = new_vreg (false, vreg_is_unsigned[v], is_u32);
            emit_ir (new IRInst () {
                op = IROp.BIN_IMM, dst = tmp, sop = bop, lhs = v, imm = 1,
                is_unsigned = vreg_is_unsigned[v], is_32bit = is_u32
            });
            if (narrow_sop_for (tn) != "")
                emit_narrow_or_mov (v, tmp, tn);
            else
                emit_ir (new IRInst () { op = IROp.MOV, dst = v, lhs = tmp });
            bce_invalidate_var (v);
            if (inc.op == "++" && bce_has_nonneg (v))
                bce_set_nonneg (v, true);
            return (need_result && !inc.is_prefix) ? old_v : v;
        }

        private static string cast_sop (bool src_fp, bool src_f32, bool dst_fp, bool dst_f32) {
            if (!src_fp && dst_fp) return dst_f32 ? "i2f" : "i2d";
            if (src_fp && !dst_fp) return src_f32 ? "f2i" : "d2i";
            if (src_fp && dst_fp && src_f32 != dst_f32) return dst_f32 ? "d2f" : "f2d";
            return "";
        }

        private int coerce_vreg (int src, bool dst_fp, bool dst_f32) {
            bool s_fp = vreg_is_fp[src];
            bool s_f32 = vreg_is_f32[src];
            string sop = cast_sop (s_fp, s_f32, dst_fp, dst_f32);
            if (sop == "") return src;
            int d = new_vreg (false, false, false, dst_fp, dst_f32);
            emit_ir (new IRInst () { op = IROp.FP_CAST, dst = d, lhs = src, sop = sop });
            return d;
        }

        private bool expr_has_fp_cmp (Expr? e) {
            if (e == null) return false;
            if (e is FloatLiteral) return true;
            if (e is VarRef) {
                int vi = lookup_var (((VarRef) e).name);
                if (vi >= 0) return var_types[vi] == ValaType.FLOAT || var_types[vi] == ValaType.DOUBLE;
                int gi = lookup_scalar_global (((VarRef) e).name);
                if (gi >= 0) return global_types[gi] == ValaType.FLOAT || global_types[gi] == ValaType.DOUBLE;
                return false;
            }
            if (e is TypeCheckExpr) {
                var tc = (TypeCheckExpr) e;
                return tc.target_type == ValaType.FLOAT || tc.target_type == ValaType.DOUBLE;
            }
            if (e is UnaryExpr) return expr_has_fp_cmp (((UnaryExpr) e).operand);
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                return expr_has_fp_cmp (b.left) || expr_has_fp_cmp (b.right);
            }
            if (e is CallExpr) {
                unowned var fn = program.find (((CallExpr) e).callee);
                return fn != null && (fn.return_type == ValaType.FLOAT || fn.return_type == ValaType.DOUBLE);
            }
            if (e is IndexExpr) {
                var ix = (IndexExpr) e;
                if (ix.target is VarRef) {
                    int vi = lookup_var (((VarRef) ix.target).name);
                    if (vi >= 0 && arr_fp_of_name (var_tnames[vi]) > 0) return true;
                }
            }
            return false;
        }

        private int lower_expr (Expr e) {
            if (e is IntLiteral) {
                int d = new_vreg ();
                emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = d, imm = ((IntLiteral) e).value });
                return d;
            }
            if (e is FloatLiteral) {
                var fl = (FloatLiteral) e;
                int d = new_vreg (false, false, false, true, fl.is_float32);
                emit_ir (new IRInst () {
                    op = IROp.FP_IMM, dst = d, imm = (int64) fl.bits, is_32bit = fl.is_float32
                });
                return d;
            }
            if (e is BoolLiteral) {
                int d = new_vreg ();
                emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = d, imm = ((BoolLiteral) e).value ? 1 : 0 });
                return d;
            }
            if (e is NullLiteral) {
                int d = new_vreg ();
                emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = d, imm = 0 });
                return d;
            }
            if (e is IncDecExpr)
                return lower_inc_dec ((IncDecExpr) e, true);
            if (e is VarRef) {
                string vname = ((VarRef) e).name;
                int vi = lookup_var (vname);
                if (vi >= 0) {
                    int v = var_vregs[vi];
                    mark_var_used (vi);
                    touch_vreg (v);
                    return v;
                }
                int gi = lookup_scalar_global (vname);
                if (gi >= 0 && (cur_owner_class == "" || lookup_var ("this") < 0)) {
                    string gtn = global_type_names[gi];
                    var gt = global_types[gi];
                    bool gfp = (gt == ValaType.FLOAT || gt == ValaType.DOUBLE);
                    bool gf32 = (gt == ValaType.FLOAT);
                    bool gu32 = (gtn == "uint32" || gtn == "uint");
                    int d = new_vreg (false, is_unsigned_name (gtn), gu32, gfp, gf32);
                    emit_ir (new IRInst () { op = IROp.GLB_LOAD, dst = d, imm = gi, is_unsigned = is_unsigned_name (gtn), is_32bit = gu32 || gf32 });
                    if (!gfp && narrow_sop_for (gtn) != "")
                        emit_narrow_or_mov (d, d, gtn);
                    return d;
                }
                if (cur_owner_class != "") {
                    unowned var ocd = program.find_class (cur_owner_class);
                    ClassField? fld = null;
                    int off = (ocd != null) ? class_field_offset_bytes (ocd, vname, out fld) : -1;
                    if (off >= 0 && fld != null) {
                        int this_vi = lookup_var ("this");
                        int this_v = var_vregs[this_vi];
                        touch_vreg (this_v);
                        bool ffp = (fld.field_type == ValaType.FLOAT || fld.field_type == ValaType.DOUBLE);
                        bool ff32 = (fld.field_type == ValaType.FLOAT);
                        bool fu32 = (fld.type_name == "uint32" || fld.type_name == "uint");
                        int d = new_vreg (false, is_unsigned_name (fld.type_name), fu32, ffp, ff32);
                        emit_ir (new IRInst () {
                            op = IROp.FLD_LOAD, dst = d, lhs = this_v, imm = off,
                            is_unsigned = is_unsigned_name (fld.type_name),
                            is_32bit = fu32 || ff32, bounds_check = false
                        });
                        return d;
                    }
                }
                if (gi >= 0) {
                    string gtn = global_type_names[gi];
                    var gt = global_types[gi];
                    bool gfp = (gt == ValaType.FLOAT || gt == ValaType.DOUBLE);
                    bool gf32 = (gt == ValaType.FLOAT);
                    bool gu32 = (gtn == "uint32" || gtn == "uint");
                    int d = new_vreg (false, is_unsigned_name (gtn), gu32, gfp, gf32);
                    emit_ir (new IRInst () { op = IROp.GLB_LOAD, dst = d, imm = gi, is_unsigned = is_unsigned_name (gtn), is_32bit = gu32 || gf32 });
                    if (!gfp && narrow_sop_for (gtn) != "")
                        emit_narrow_or_mov (d, d, gtn);
                    return d;
                }
                return new_vreg ();
            }
            if (e is UnaryExpr) {
                var u = (UnaryExpr) e;
                if (u.op == "!" && u.operand is BinaryExpr) {
                    var b = (BinaryExpr) u.operand;
                    string inv_op = "";
                    if (b.op == "==") inv_op = "!=";
                    else if (b.op == "!=") inv_op = "==";
                    else if (b.op == "<") inv_op = ">=";
                    else if (b.op == "<=") inv_op = ">";
                    else if (b.op == ">") inv_op = "<=";
                    else if (b.op == ">=") inv_op = "<";
                    if (inv_op != "" && !expr_has_fp_cmp (b)) {
                        return lower_expr (new BinaryExpr () {
                            op = inv_op, left = b.left, right = b.right
                        });
                    }
                }
                int s = lower_expr (u.operand);
                if (vreg_is_fp[s] && u.op == "-") {
                    int d = new_vreg (false, false, false, true, vreg_is_f32[s]);
                    emit_ir (new IRInst () { op = IROp.FP_UNARY, dst = d, sop = "-", lhs = s, is_32bit = vreg_is_f32[s] });
                    return d;
                }
                int d = new_vreg ();
                emit_ir (new IRInst () { op = IROp.UNARY, dst = d, sop = u.op, lhs = s });
                return d;
            }
            if (e is TypeCheckExpr) {
                var tc = (TypeCheckExpr) e;
                int64 cval = 0;
                if (tc.op == "cast" && tc.target_type == ValaType.INT && eval_const_int (tc, out cval)) {
                    int d = new_vreg (false, is_unsigned_name (tc.target_type_name));
                    emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = d, imm = cval });
                    return d;
                }
                int s = lower_expr (tc.operand);
                if (tc.target_type == ValaType.FLOAT || tc.target_type == ValaType.DOUBLE) {
                    return coerce_vreg (s, true, tc.target_type == ValaType.FLOAT);
                }
                if (vreg_is_fp[s] && tc.target_type == ValaType.INT) {
                    int iv = coerce_vreg (s, false, false);
                    if (narrow_sop_for (tc.target_type_name) != "") {
                        string nsop = narrow_sop_for (tc.target_type_name);
                        bool is_u32_t = (nsop == "zext32");
                        int d = new_vreg (false, is_unsigned_name (tc.target_type_name), is_u32_t);
                        emit_ir (new IRInst () { op = IROp.UNARY, dst = d, sop = nsop, lhs = iv });
                        return d;
                    }
                    return iv;
                }
                if (tc.target_type == ValaType.BOOL) {
                    int d = new_vreg ();
                    if (vreg_is_fp[s]) {
                        int zv = new_vreg (false, false, false, true, vreg_is_f32[s]);
                        emit_ir (new IRInst () { op = IROp.FP_IMM, dst = zv, imm = 0, is_32bit = vreg_is_f32[s] });
                        emit_ir (new IRInst () { op = IROp.FP_CMP_SET, dst = d, sop = "!=", lhs = s, rhs = zv, is_32bit = vreg_is_f32[s] });
                        return d;
                    }
                    emit_ir (new IRInst () { op = IROp.BIN_IMM, sop = "!=", dst = d, lhs = s, imm = 0 });
                    return d;
                }
                if (narrow_sop_for (tc.target_type_name) != "") {
                    string nsop = narrow_sop_for (tc.target_type_name);
                    bool is_u32_t = (nsop == "zext32");
                    if (is_u32_t && vreg_is_u32[s])
                        return s;
                    if (tc.operand is VarRef) {
                        int vi = lookup_var (((VarRef) tc.operand).name);
                        if (vi >= 0 && narrow_sop_for (var_tnames[vi]) == nsop)
                            return s;
                    }
                    int d = new_vreg (false, is_unsigned_name (tc.target_type_name), is_u32_t);
                    emit_ir (new IRInst () { op = IROp.UNARY, dst = d, sop = nsop, lhs = s });
                    return d;
                }
                bool uns = is_unsigned_name (tc.target_type_name);
                if (vreg_is_unsigned[s] == uns)
                    return s;
                int d = new_vreg ();
                vreg_is_unsigned[d] = uns;
                emit_ir (new IRInst () { op = IROp.MOV, dst = d, lhs = s });
                return d;
            }
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                int rot_d = try_lower_rotate_or (b);
                if (rot_d >= 0)
                    return rot_d;
                if (b.op == "&&" || b.op == "||") {
                    int d = new_vreg ();
                    int bb_rhs = new_bb ();
                    int bb_short = new_bb ();
                    int bb_join = new_bb ();
                    int lv = lower_expr (b.left);
                    if (b.op == "&&") {
                        emit_ir (new IRInst () { op = IROp.TEST_JMP_FALSE, lhs = lv, target_bb = bb_short });
                    } else {
                        emit_ir (new IRInst () { op = IROp.CMP_IMM_JMP_FALSE, sop = "==", lhs = lv, imm = 0, target_bb = bb_short });
                    }
                    if (bb_rhs != cur_bb + 1)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_rhs });
                    blocks[cur_bb].succs.add (bb_rhs);
                    blocks[cur_bb].succs.add (bb_short);
                    cur_bb = bb_rhs;
                    int rv = lower_expr (b.right);
                    bool rhs_is_bool = (b.right is BoolLiteral)
                        || (b.right is UnaryExpr && ((UnaryExpr) b.right).op == "!");
                    if (!rhs_is_bool && b.right is BinaryExpr) {
                        string rop = ((BinaryExpr) b.right).op;
                        rhs_is_bool = (rop == "==" || rop == "!=" || rop == "<" || rop == "<="
                                       || rop == ">" || rop == ">=" || rop == "&&" || rop == "||");
                    }
                    if (rhs_is_bool) {
                        emit_ir (new IRInst () { op = IROp.MOV, dst = d, lhs = rv });
                    } else {
                        emit_ir (new IRInst () { op = IROp.BIN_IMM, sop = "!=", dst = d, lhs = rv, imm = 0 });
                    }
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                    blocks[cur_bb].succs.add (bb_join);
                    cur_bb = bb_short;
                    emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = d, imm = (b.op == "&&") ? 0 : 1 });
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                    blocks[cur_bb].succs.add (bb_join);
                    cur_bb = bb_join;
                    return d;
                }
                if (b.op == "+" && (b.left is BinaryExpr || b.right is BinaryExpr) && expr_has_fp_cmp (b)) {
                    BinaryExpr? mul_e = null;
                    Expr? add_e = null;
                    bool mul_first = true;
                    if (b.left is BinaryExpr && ((BinaryExpr) b.left).op == "*") {
                        mul_e = (BinaryExpr) b.left;
                        add_e = b.right;
                    } else if (b.right is BinaryExpr && ((BinaryExpr) b.right).op == "*") {
                        mul_e = (BinaryExpr) b.right;
                        add_e = b.left;
                        mul_first = false;
                    }
                    if (mul_e != null && add_e != null) {
                        int av, bv, cv;
                        if (mul_first) {
                            av = lower_expr (mul_e.left);
                            bv = lower_expr (mul_e.right);
                            cv = lower_expr (add_e);
                        } else {
                            cv = lower_expr (add_e);
                            av = lower_expr (mul_e.left);
                            bv = lower_expr (mul_e.right);
                        }
                        if (vreg_is_fp[av] || vreg_is_fp[bv] || vreg_is_fp[cv]) {
                            bool res_f32 = (!vreg_is_fp[av] || vreg_is_f32[av])
                                        && (!vreg_is_fp[bv] || vreg_is_f32[bv])
                                        && (!vreg_is_fp[cv] || vreg_is_f32[cv]);
                            av = coerce_vreg (av, true, res_f32);
                            bv = coerce_vreg (bv, true, res_f32);
                            cv = coerce_vreg (cv, true, res_f32);
                            int d = new_vreg (false, false, false, true, res_f32);
                            emit_ir (new IRInst () {
                                op = IROp.FP_FMA, dst = d, lhs = av, rhs = bv, aux1 = cv, is_32bit = res_f32
                            });
                            return d;
                        }
                    }
                }
                int lv = lower_expr (b.left);
                // Power-of-two divisor: lower to shifts/ands so the register
                // allocator never has to pin rax/rdx/rcx for an idiv.
                if ((b.op == "/" || b.op == "%") && b.right is IntLiteral) {
                    int64 dv = ((IntLiteral) b.right).value;
                    int pk = pow2_exponent (dv);
                    bool lu = vreg_is_unsigned[lv];
                    if (pk == 0) {
                        if (b.op == "/")
                            return lv;
                        int z = new_vreg (false, lu);
                        emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = z, imm = 0 });
                        return z;
                    }
                    if (pk > 0 && (pk <= 31 || (lu && b.op == "/"))) {
                        int64 mask = (((int64) 1) << pk) - 1;
                        if (lu) {
                            int d = new_vreg (false, true);
                            emit_ir (new IRInst () {
                                op = IROp.BIN_IMM, dst = d,
                                sop = (b.op == "/") ? ">>" : "&", lhs = lv,
                                imm = (b.op == "/") ? pk : mask, is_unsigned = true
                            });
                            return d;
                        }
                        // Signed: truncate toward zero, so bias by the sign
                        // mask before the arithmetic shift.
                        int sign = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.BIN_IMM, dst = sign, sop = ">>", lhs = lv,
                            imm = 63, is_unsigned = false
                        });
                        int corr = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.BIN_IMM, dst = corr, sop = "&", lhs = sign,
                            imm = mask, is_unsigned = false
                        });
                        int sum = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.BIN, dst = sum, sop = "+", lhs = lv, rhs = corr,
                            is_unsigned = false
                        });
                        int q = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.BIN_IMM, dst = q, sop = ">>", lhs = sum,
                            imm = pk, is_unsigned = false
                        });
                        if (b.op == "/")
                            return q;
                        int qd = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.BIN_IMM, dst = qd, sop = "<<", lhs = q,
                            imm = pk, is_unsigned = false
                        });
                        int r = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.BIN, dst = r, sop = "-", lhs = lv, rhs = qd,
                            is_unsigned = false
                        });
                        return r;
                    }
                }
                // Constant divisor that is not a power of two: mulhi + shift
                // with a verified reciprocal, so no rax/rdx/rcx constraint.
                if ((b.op == "/" || b.op == "%") && b.right is IntLiteral) {
                    var mrec = DivReciprocal.lookup (((IntLiteral) b.right).value);
                    if (mrec != null) {
                        bool lu = vreg_is_unsigned[lv];
                        int mv = new_vreg (false, true);
                        emit_ir (new IRInst () {
                            op = IROp.MOV_IMM, dst = mv, imm = (int64) mrec.multiplier
                        });
                        int ax = lv;
                        int sg = -1;
                        if (!lu) {
                            sg = new_vreg (false, true);
                            emit_ir (new IRInst () {
                                op = IROp.BIN_IMM, dst = sg, sop = ">>", lhs = lv,
                                imm = 63, is_unsigned = false
                            });
                            int x1 = new_vreg (false, true);
                            emit_ir (new IRInst () {
                                op = IROp.BIN, dst = x1, sop = "^", lhs = lv, rhs = sg,
                                is_unsigned = true
                            });
                            int x2 = new_vreg (false, true);
                            emit_ir (new IRInst () {
                                op = IROp.BIN, dst = x2, sop = "-", lhs = x1, rhs = sg,
                                is_unsigned = true
                            });
                            ax = x2;
                        }
                        int hi = new_vreg (false, true);
                        emit_ir (new IRInst () { op = IROp.MULHI, dst = hi, lhs = ax, rhs = mv });
                        int q = new_vreg (false, true);
                        emit_ir (new IRInst () {
                            op = IROp.BIN_IMM, dst = q, sop = ">>", lhs = hi,
                            imm = mrec.shift, is_unsigned = true
                        });
                        if (!lu) {
                            int n1 = new_vreg (false, true);
                            emit_ir (new IRInst () {
                                op = IROp.BIN, dst = n1, sop = "^", lhs = q, rhs = sg,
                                is_unsigned = true
                            });
                            int n2 = new_vreg (false, lu);
                            emit_ir (new IRInst () {
                                op = IROp.BIN, dst = n2, sop = "-", lhs = n1, rhs = sg,
                                is_unsigned = lu
                            });
                            q = n2;
                        }
                        if (b.op == "/")
                            return q;
                        int dv = new_vreg (false, true);
                        emit_ir (new IRInst () {
                            op = IROp.MOV_IMM, dst = dv, imm = ((IntLiteral) b.right).value
                        });
                        int qd = new_vreg (false, lu);
                        emit_ir (new IRInst () {
                            op = IROp.BIN, dst = qd, sop = "*", lhs = q, rhs = dv,
                            is_unsigned = lu
                        });
                        int rm = new_vreg (false, lu);
                        emit_ir (new IRInst () {
                            op = IROp.BIN, dst = rm, sop = "-", lhs = lv, rhs = qd,
                            is_unsigned = lu
                        });
                        return rm;
                    }
                }
                int64 imm = 0;
                if (b.op != "/" && b.op != "%" && eval_const_int (b.right, out imm)) {
                    bool shift_ok = (b.op != "<<" && b.op != ">>") || (imm >= 0 && imm < 64);
                    bool u32_op = vreg_is_u32[lv]
                        && (b.op == "+" || b.op == "-" || b.op == "*"
                            || b.op == "&" || b.op == "|" || b.op == "^"
                            || b.op == "<<" || b.op == ">>")
                        && (!(b.op == "<<" || b.op == ">>") || (imm >= 0 && imm < 32));
                    bool imm_ok = u32_op
                        ? (imm >= 0 && imm <= (int64) uint32.MAX)
                        : (imm >= int32.MIN && imm <= int32.MAX);
                    if (shift_ok && imm_ok) {
                        int d = new_vreg (false, vreg_is_unsigned[lv], u32_op);
                        emit_ir (new IRInst () {
                            op = IROp.BIN_IMM, dst = d, sop = b.op, lhs = lv, imm = imm,
                            is_unsigned = vreg_is_unsigned[lv], is_32bit = u32_op
                        });
                        return d;
                    }
                }
                int rv = lower_expr (b.right);
                if (vreg_is_fp[lv] || vreg_is_fp[rv]) {
                    bool res_f32 = (!vreg_is_fp[lv] || vreg_is_f32[lv])
                                && (!vreg_is_fp[rv] || vreg_is_f32[rv]);
                    lv = coerce_vreg (lv, true, res_f32);
                    rv = coerce_vreg (rv, true, res_f32);
                    bool is_cmp = (b.op == "==" || b.op == "!=" || b.op == "<" || b.op == "<=" || b.op == ">" || b.op == ">=");
                    if (is_cmp) {
                        int d = new_vreg ();
                        emit_ir (new IRInst () {
                            op = IROp.FP_CMP_SET, dst = d, sop = b.op, lhs = lv, rhs = rv, is_32bit = res_f32
                        });
                        return d;
                    }
                    int d = new_vreg (false, false, false, true, res_f32);
                    emit_ir (new IRInst () {
                        op = IROp.FP_BIN, dst = d, sop = b.op, lhs = lv, rhs = rv, is_32bit = res_f32
                    });
                    return d;
                }
                bool u32_bin = vreg_is_u32[lv] && vreg_is_u32[rv]
                    && (b.op == "+" || b.op == "-" || b.op == "*"
                        || b.op == "&" || b.op == "|" || b.op == "^");
                int d = new_vreg (false, vreg_is_unsigned[lv] || vreg_is_unsigned[rv], u32_bin);
                emit_ir (new IRInst () {
                    op = IROp.BIN, dst = d, sop = b.op, lhs = lv, rhs = rv,
                    is_unsigned = vreg_is_unsigned[lv] || vreg_is_unsigned[rv],
                    is_32bit = u32_bin
                });
                return d;
            }
            if (e is IndexExpr) {
                var ix = (IndexExpr) e;
                int av = var_vregs[lookup_var (((VarRef) ix.target).name)];
                if (!vreg_elem_known[av]) { unsupported_layout = true; return 0; }
                int iv = lower_expr (ix.index);
                int afp = vreg_arr_fp[av];
                int d = new_vreg (false, false, false, afp > 0, afp == 1);
                bool bc = !bce_is_safe (av, ix.index);
                emit_ir (new IRInst () {
                    op = IROp.ARR_LOAD, dst = d, lhs = av, rhs = iv, bounds_check = bc
                });
                return d;
            }
            if (e is MemberAccessExpr) {
                var ma = (MemberAccessExpr) e;
                string tname = ((VarRef) ma.target).name;
                int vi = lookup_var (tname);
                int tv = var_vregs[vi];
                touch_vreg (tv);
                if (ma.member == "length" && var_types[vi] == ValaType.ARRAY) {
                    int d = new_vreg ();
                    emit_ir (new IRInst () { op = IROp.ARR_LEN, dst = d, lhs = tv });
                    return d;
                }
                unowned var cd = program.find_class (var_tnames[vi]);
                ClassField? fld = null;
                int off = class_field_offset_bytes (cd, ma.member, out fld);
                bool ffp = (fld.field_type == ValaType.FLOAT || fld.field_type == ValaType.DOUBLE);
                bool ff32 = (fld.field_type == ValaType.FLOAT);
                bool fu32 = (fld.type_name == "uint32" || fld.type_name == "uint");
                int d = new_vreg (false, is_unsigned_name (fld.type_name), fu32, ffp, ff32);
                emit_ir (new IRInst () {
                    op = IROp.FLD_LOAD, dst = d, lhs = tv, imm = off,
                    is_unsigned = is_unsigned_name (fld.type_name),
                    is_32bit = fu32 || ff32, bounds_check = (tname != "this")
                });
                return d;
            }
            if (e is MethodCallExpr) {
                var mc = (MethodCallExpr) e;
                string tname = ((VarRef) mc.target).name;
                int vi = lookup_var (tname);
                int tv = var_vregs[vi];
                touch_vreg (tv);
                unowned var cd = program.find_class (var_tnames[vi]);
                unowned var m = find_class_method (cd, mc.method_name);
                bool devirt = can_devirtualize_method (m, cd);
                bool ru32 = (m.return_type == ValaType.INT)
                    && (m.return_type_name == "uint32" || m.return_type_name == "uint");
                bool rfp = (m.return_type == ValaType.FLOAT || m.return_type == ValaType.DOUBLE);
                bool rf32 = (m.return_type == ValaType.FLOAT);
                int d = new_vreg (m.return_type == ValaType.ARRAY,
                                  is_unsigned_name (m.return_type_name), ru32, rfp, rf32);
                if (m.return_type == ValaType.ARRAY) {
                    set_elem_kind (d, ElemLayout.kind (m.return_type_name));
                    vreg_arr_fp[d] = arr_fp_of_name (m.return_type_name);
                }

                if (devirt && can_inline_callee (m)) {
                    var avs = new GenericArray<int> ();
                    avs.add (tv);
                    for (int i = 0; i < mc.args.length; i++)
                        avs.add (lower_expr (mc.args[i]));
                    if (tname != "this")
                        emit_ir (new IRInst () { op = IROp.NULL_CHECK, lhs = tv });
                    inline_depth++;
                    inline_function_body (m, avs, d);
                    inline_depth--;
                    return d;
                }

                if (unswitch_var != "" && tname == unswitch_var && m.vtable_slot == unswitch_slot) {
                    unowned var um = program.find (unswitch_impl);
                    if (um != null && can_inline_callee (um)) {
                        var avs = new GenericArray<int> ();
                        avs.add (tv);
                        for (int i = 0; i < mc.args.length; i++)
                            avs.add (lower_expr (mc.args[i]));
                        inline_depth++;
                        inline_function_body (um, avs, d);
                        inline_depth--;
                        return d;
                    }
                }

                if (!devirt && cd != null && m.vtable_slot >= 0) {
                    unowned var cha_m = find_cha_monomorphic_target (cd, m.vtable_slot);
                    if (cha_m != null) {
                        var avs = new GenericArray<int> ();
                        avs.add (tv);
                        for (int i = 0; i < mc.args.length; i++)
                            avs.add (lower_expr (mc.args[i]));
                        if (can_inline_callee (cha_m)) {
                            if (tname != "this")
                                emit_ir (new IRInst () { op = IROp.NULL_CHECK, lhs = tv });
                            inline_depth++;
                            inline_function_body (cha_m, avs, d);
                            inline_depth--;
                            return d;
                        }
                        var c_ins = new IRInst () {
                            op = IROp.CALL, dst = d, str_val = cha_m.name,
                            bounds_check = (tname != "this")
                        };
                        for (int i = 0; i < avs.length; i++)
                            c_ins.args.add (avs[i]);
                        emit_ir (c_ins);
                        return d;
                    }
                }

                if (!devirt && cd != null && m.vtable_slot >= 0) {
                    unowned var cand_cd = find_speculative_target (cd, m.vtable_slot);
                    if (cand_cd != null) {
                        unowned var cand_m = program.find (cand_cd.vtable_impl_symbols[m.vtable_slot]);
                        if (cand_m != null) {
                            var avs = new GenericArray<int> ();
                            avs.add (tv);
                            for (int i = 0; i < mc.args.length; i++)
                                avs.add (lower_expr (mc.args[i]));
                            int bb_fast = new_bb ();
                            int bb_slow = new_bb ();
                            int bb_join = new_bb ();
                            emit_ir (new IRInst () {
                                op = IROp.VPTR_CMP_JMP_FALSE, lhs = tv,
                                imm = cand_cd.vtable_rodata_offset,
                                target_bb = bb_slow, bounds_check = (tname != "this")
                            });
                            blocks[cur_bb].succs.add (bb_fast);
                            blocks[cur_bb].succs.add (bb_slow);

                            cur_bb = bb_fast;
                            inline_depth++;
                            inline_function_body (cand_m, avs, d);
                            inline_depth--;
                            emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                            blocks[cur_bb].succs.add (bb_join);

                            cur_bb = bb_slow;
                            var slow_ins = new IRInst () {
                                op = IROp.CALL_VTABLE, dst = d, str_val = m.name,
                                imm = m.vtable_slot, bounds_check = false
                            };
                            for (int i = 0; i < avs.length; i++)
                                slow_ins.args.add (avs[i]);
                            emit_ir (slow_ins);
                            emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                            blocks[cur_bb].succs.add (bb_join);

                            cur_bb = bb_join;
                            return d;
                        }
                    }
                }

                var ins = new IRInst () {
                    op = devirt ? IROp.CALL : IROp.CALL_VTABLE,
                    dst = d, str_val = m.name,
                    imm = m.vtable_slot, bounds_check = (tname != "this")
                };
                ins.args.add (tv);
                for (int i = 0; i < mc.args.length; i++)
                    ins.args.add (lower_expr (mc.args[i]));
                emit_ir (ins);
                return d;
            }
            if (e is CallExpr) {
                var c = (CallExpr) e;
                unowned var callee_f = program.find (c.callee);
                if (callee_f != null && can_inline_callee (callee_f)) {
                    var avs = new GenericArray<int> ();
                    for (int i = 0; i < c.args.length; i++)
                        avs.add (lower_expr (c.args[i]));
                    bool cu32 = (callee_f.return_type == ValaType.INT)
                        && (callee_f.return_type_name == "uint32" || callee_f.return_type_name == "uint");
                    bool cfp = (callee_f.return_type == ValaType.FLOAT || callee_f.return_type == ValaType.DOUBLE);
                    bool cf32 = (callee_f.return_type == ValaType.FLOAT);
                    int d = new_vreg (callee_f.return_type == ValaType.ARRAY,
                                      is_unsigned_name (callee_f.return_type_name), cu32, cfp, cf32);
                    if (callee_f.return_type == ValaType.ARRAY) {
                        set_elem_kind (d, ElemLayout.kind (callee_f.return_type_name));
                        vreg_arr_fp[d] = arr_fp_of_name (callee_f.return_type_name);
                    }
                    inline_depth++;
                    inline_function_body (callee_f, avs, d);
                    inline_depth--;
                    return d;
                }
                var ins = new IRInst () { op = IROp.CALL, str_val = c.callee, bounds_check = false };
                for (int i = 0; i < c.args.length; i++)
                    ins.args.add (lower_expr (c.args[i]));
                bool cfp = (callee_f != null && (callee_f.return_type == ValaType.FLOAT || callee_f.return_type == ValaType.DOUBLE));
                bool cf32 = (callee_f != null && callee_f.return_type == ValaType.FLOAT);
                int d = new_vreg (callee_f != null && callee_f.return_type == ValaType.ARRAY,
                                  callee_f != null && is_unsigned_name (callee_f.return_type_name),
                                  false, cfp, cf32);
                ins.dst = d;
                if (callee_f != null && callee_f.return_type == ValaType.ARRAY) {
                    set_elem_kind (d, ElemLayout.kind (callee_f.return_type_name));
                    vreg_arr_fp[d] = arr_fp_of_name (callee_f.return_type_name);
                }
                emit_ir (ins);
                return d;
            }
            if (e is ArrayNewExpr) {
                var an = (ArrayNewExpr) e;
                int lv = lower_expr (an.length_expr);
                int d = new_vreg (true, false);
                set_elem_kind (d, ElemLayout.kind (an.elem_type_name));
                vreg_arr_fp[d] = (an.elem_type == ValaType.FLOAT) ? 1 : (an.elem_type == ValaType.DOUBLE ? 2 : 0);
                emit_ir (new IRInst () { op = IROp.ARR_NEW, dst = d, lhs = lv });
                return d;
            }
            if (e is TernaryExpr) {
                var te = (TernaryExpr) e;
                bool dfp = expr_has_fp_cmp (te.then_expr) || expr_has_fp_cmp (te.else_expr);
                int d = new_vreg (false, false, false, dfp, false);
                int bb_then = new_bb ();
                int bb_else = new_bb ();
                int bb_join = new_bb ();
                lower_cond_jump_false (te.condition, bb_else, bb_then);
                cur_bb = bb_then;
                int tv = lower_expr (te.then_expr);
                if (dfp) tv = coerce_vreg (tv, true, false);
                emit_ir (new IRInst () { op = IROp.MOV, dst = d, lhs = tv });
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                blocks[cur_bb].succs.add (bb_join);
                cur_bb = bb_else;
                int ev = lower_expr (te.else_expr);
                if (dfp) ev = coerce_vreg (ev, true, false);
                emit_ir (new IRInst () { op = IROp.MOV, dst = d, lhs = ev });
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                blocks[cur_bb].succs.add (bb_join);
                cur_bb = bb_join;
                return d;
            }
            if (e is CoalesceExpr) {
                var ce = (CoalesceExpr) e;
                int d = new_vreg ();
                int lv = lower_expr (ce.left);
                int bb_rhs = new_bb ();
                int bb_nonnull = new_bb ();
                int bb_join = new_bb ();
                emit_ir (new IRInst () { op = IROp.TEST_JMP_FALSE, lhs = lv, target_bb = bb_rhs });
                if (cur_bb + 1 != bb_nonnull)
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_nonnull });
                blocks[cur_bb].succs.add (bb_nonnull);
                blocks[cur_bb].succs.add (bb_rhs);
                cur_bb = bb_nonnull;
                emit_ir (new IRInst () { op = IROp.MOV, dst = d, lhs = lv });
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                blocks[cur_bb].succs.add (bb_join);
                cur_bb = bb_rhs;
                int rv = lower_expr (ce.right);
                emit_ir (new IRInst () { op = IROp.MOV, dst = d, lhs = rv });
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_join });
                blocks[cur_bb].succs.add (bb_join);
                cur_bb = bb_join;
                return d;
            }
            if (e is ClassNewExpr) {
                var cn = (ClassNewExpr) e;
                unowned var cd = (!) program.find_class (cn.class_name);
                bool slots_ok = false;
                int slots = class_total_field_slots (cd, out slots_ok);
                int d = new_vreg ();
                emit_ir (new IRInst () {
                    op = IROp.CLS_NEW, dst = d, imm = (int64) (8 * slots),
                    aux1 = cd.vtable_rodata_offset
                });
                if (!cd.has_trivial_init) {
                    var init_ins = new IRInst () {
                        op = IROp.CALL, dst = -1, str_val = @"__planc_init_$(cd.name)",
                        bounds_check = false
                    };
                    init_ins.args.add (d);
                    emit_ir (init_ins);
                }
                if (cd.ctor != null) {
                    var c_ins = new IRInst () {
                        op = IROp.CALL, dst = -1, str_val = cd.ctor.name,
                        bounds_check = false
                    };
                    c_ins.args.add (d);
                    for (int i = 0; i < cn.args.length; i++)
                        c_ins.args.add (lower_expr (cn.args[i]));
                    emit_ir (c_ins);
                }
                return d;
            }
            return new_vreg ();
        }

        private void lower_cond_jump_false (Expr cond, int target_bb, int fall_bb) {
            if (cond is UnaryExpr && ((UnaryExpr) cond).op == "!") {
                lower_cond_jump_true (((UnaryExpr) cond).operand, target_bb, fall_bb);
                return;
            }
            if (cond is BinaryExpr) {
                var b = (BinaryExpr) cond;
                if (b.op == "&&") {
                    int rhs_bb = new_bb ();
                    lower_cond_jump_false (b.left, target_bb, rhs_bb);
                    cur_bb = rhs_bb;
                    lower_cond_jump_false (b.right, target_bb, fall_bb);
                    return;
                }
                if (b.op == "||") {
                    int rhs_bb = new_bb ();
                    lower_cond_jump_true (b.left, fall_bb, rhs_bb);
                    cur_bb = rhs_bb;
                    lower_cond_jump_false (b.right, target_bb, fall_bb);
                    return;
                }
                if (b.op == "==" || b.op == "!=" || b.op == "<" || b.op == "<=" || b.op == ">" || b.op == ">=") {
                    int lv = lower_expr (b.left);
                    if (!vreg_is_fp[lv] && b.right is IntLiteral) {
                        int64 imm = ((IntLiteral) b.right).value;
                        if (imm >= int32.MIN && imm <= int32.MAX) {
                            emit_ir (new IRInst () {
                                op = IROp.CMP_IMM_JMP_FALSE, sop = b.op, lhs = lv, imm = imm,
                                target_bb = target_bb, is_unsigned = vreg_is_unsigned[lv]
                            });
                            if (fall_bb != cur_bb + 1)
                                emit_ir (new IRInst () { op = IROp.JMP, target_bb = fall_bb });
                            blocks[cur_bb].succs.add (fall_bb);
                            blocks[cur_bb].succs.add (target_bb);
                            return;
                        }
                    }
                    int rv = lower_expr (b.right);
                    if (vreg_is_fp[lv] || vreg_is_fp[rv]) {
                        bool cmp_f32 = (!vreg_is_fp[lv] || vreg_is_f32[lv])
                                    && (!vreg_is_fp[rv] || vreg_is_f32[rv]);
                        lv = coerce_vreg (lv, true, cmp_f32);
                        rv = coerce_vreg (rv, true, cmp_f32);
                        emit_ir (new IRInst () {
                            op = IROp.FP_CMP_JMP_FALSE, sop = b.op, lhs = lv, rhs = rv,
                            target_bb = target_bb, is_32bit = cmp_f32
                        });
                    } else {
                        emit_ir (new IRInst () {
                            op = IROp.CMP_JMP_FALSE, sop = b.op, lhs = lv, rhs = rv,
                            target_bb = target_bb, is_unsigned = vreg_is_unsigned[lv] || vreg_is_unsigned[rv]
                        });
                    }
                    if (fall_bb != cur_bb + 1)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = fall_bb });
                    blocks[cur_bb].succs.add (fall_bb);
                    blocks[cur_bb].succs.add (target_bb);
                    return;
                }
            }
            int cv = lower_expr (cond);
            emit_ir (new IRInst () { op = IROp.TEST_JMP_FALSE, lhs = cv, target_bb = target_bb });
            if (fall_bb != cur_bb + 1)
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = fall_bb });
            blocks[cur_bb].succs.add (fall_bb);
            blocks[cur_bb].succs.add (target_bb);
        }

        private static string negate_cmp_op (string op) {
            if (op == "==") return "!=";
            if (op == "!=") return "==";
            if (op == "<") return ">=";
            if (op == "<=") return ">";
            if (op == ">") return "<=";
            return "<";
        }

        private void lower_cond_jump_true (Expr cond, int target_bb, int fall_bb) {
            if (cond is UnaryExpr && ((UnaryExpr) cond).op == "!") {
                lower_cond_jump_false (((UnaryExpr) cond).operand, target_bb, fall_bb);
                return;
            }
            if (cond is BinaryExpr) {
                var b = (BinaryExpr) cond;
                if (b.op == "||") {
                    int rhs_bb = new_bb ();
                    lower_cond_jump_true (b.left, target_bb, rhs_bb);
                    cur_bb = rhs_bb;
                    lower_cond_jump_true (b.right, target_bb, fall_bb);
                    return;
                }
                if (b.op == "&&") {
                    int rhs_bb = new_bb ();
                    lower_cond_jump_false (b.left, fall_bb, rhs_bb);
                    cur_bb = rhs_bb;
                    lower_cond_jump_true (b.right, target_bb, fall_bb);
                    return;
                }
                if (b.op == "==" || b.op == "!=" || b.op == "<" || b.op == "<=" || b.op == ">" || b.op == ">=") {
                    string nop = negate_cmp_op (b.op);
                    int lv = lower_expr (b.left);
                    if (b.right is IntLiteral) {
                        int64 imm = ((IntLiteral) b.right).value;
                        if (imm >= -2147483648L && imm <= 2147483647L) {
                            emit_ir (new IRInst () {
                                op = IROp.CMP_IMM_JMP_FALSE, sop = nop, lhs = lv, imm = imm,
                                target_bb = target_bb, is_unsigned = vreg_is_unsigned[lv]
                            });
                            if (fall_bb != cur_bb + 1)
                                emit_ir (new IRInst () { op = IROp.JMP, target_bb = fall_bb });
                            blocks[cur_bb].succs.add (fall_bb);
                            blocks[cur_bb].succs.add (target_bb);
                            return;
                        }
                    }
                    int rv = lower_expr (b.right);
                    emit_ir (new IRInst () {
                        op = IROp.CMP_JMP_FALSE, sop = nop, lhs = lv, rhs = rv,
                        target_bb = target_bb, is_unsigned = vreg_is_unsigned[lv] || vreg_is_unsigned[rv]
                    });
                    if (fall_bb != cur_bb + 1)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = fall_bb });
                    blocks[cur_bb].succs.add (fall_bb);
                    blocks[cur_bb].succs.add (target_bb);
                    return;
                }
            }
            lower_cond_jump_false (cond, fall_bb, target_bb);
        }

        private bool bce_has_nonneg (int v) {
            for (int i = 0; i < bce_nonneg.length; i++) {
                if (bce_nonneg[i] == v) return true;
            }
            return false;
        }

        private void bce_set_nonneg (int v, bool on) {
            for (int i = 0; i < bce_nonneg.length; i++) {
                if (bce_nonneg[i] == v) {
                    if (!on) bce_nonneg.remove_index (i);
                    return;
                }
            }
            if (on) bce_nonneg.add (v);
        }

        private void bce_invalidate_var (int v) {
            for (int i = bce_arr_vregs.length - 1; i >= 0; i--) {
                if (bce_arr_vregs[i] == v || bce_arr_var[i] == v || bce_arr_ma[i] == v || bce_arr_mb[i] == v) {
                    bce_arr_vregs.remove_index (i);
                    bce_arr_const.remove_index (i);
                    bce_arr_var.remove_index (i);
                    bce_arr_off.remove_index (i);
                    bce_arr_ma.remove_index (i);
                    bce_arr_mb.remove_index (i);
                }
            }
            for (int i = bce_len_alias_v.length - 1; i >= 0; i--) {
                if (bce_len_alias_v[i] == v || bce_len_alias_arr[i] == v) {
                    bce_len_alias_v.remove_index (i);
                    bce_len_alias_arr.remove_index (i);
                }
            }
            for (int i = bce_mul_v.length - 1; i >= 0; i--) {
                if (bce_mul_v[i] == v || bce_mul_a[i] == v || bce_mul_b[i] == v) {
                    bce_mul_v.remove_index (i);
                    bce_mul_a.remove_index (i);
                    bce_mul_b.remove_index (i);
                }
            }
        }

        private void bce_record_arr (int av, Expr len_e) {
            int lc = -1;
            int lv = -1;
            int lo = 0;
            int ma = -1;
            int mb = -1;
            if (len_e is IntLiteral) {
                int64 v64 = ((IntLiteral) len_e).value;
                if (v64 >= 0 && v64 <= 1073741824) lc = (int) v64;
            } else if (len_e is VarRef) {
                int idx = lookup_var (((VarRef) len_e).name);
                if (idx >= 0) lv = var_vregs[idx];
            } else if (len_e is BinaryExpr) {
                var b = (BinaryExpr) len_e;
                if ((b.op == "+" || b.op == "-") && b.left is VarRef && b.right is IntLiteral) {
                    int idx = lookup_var (((VarRef) b.left).name);
                    int64 rv = ((IntLiteral) b.right).value;
                    if (idx >= 0 && rv >= -1073741824 && rv <= 1073741824) {
                        lv = var_vregs[idx];
                        lo = (b.op == "+") ? (int) rv : (int) (-rv);
                    }
                } else if (b.op == "*" && b.left is VarRef && b.right is VarRef) {
                    int ia = lookup_var (((VarRef) b.left).name);
                    int ib = lookup_var (((VarRef) b.right).name);
                    if (ia >= 0 && ib >= 0) {
                        ma = var_vregs[ia];
                        mb = var_vregs[ib];
                    }
                }
            }
            if (lc >= 0 || lv >= 0 || ma >= 0) {
                bce_arr_vregs.add (av);
                bce_arr_const.add (lc);
                bce_arr_var.add (lv);
                bce_arr_off.add (lo);
                bce_arr_ma.add (ma);
                bce_arr_mb.add (mb);
            }
        }

        // This backend refuses `ref`/`out`, so a call cannot write through its
        // arguments; the traversal itself is shared with the AST backend.
        private bool bce_stmt_modifies (Statement? s, string vname) {
            return Effects.modifies_stmt (s, vname, false);
        }

        private bool bce_expr_modifies (Expr? e, string vname) {
            return Effects.modifies_expr (e, vname, false);
        }
        private bool bce_stmt_only_inc (Statement? s, string vname) {
            if (s == null) return true;
            if (s is AssignStatement) {
                var a = (AssignStatement) s;
                if (a.name != vname) return !bce_expr_modifies (a.value, vname);
                if (a.value is BinaryExpr) {
                    var b = (BinaryExpr) a.value;
                    if (b.op == "+" && b.left is VarRef && ((VarRef) b.left).name == vname
                        && b.right is IntLiteral && ((IntLiteral) b.right).value >= 0)
                        return true;
                }
                return false;
            }
            if (s is ExprStatement) {
                var es = (ExprStatement) s;
                if (es.expr is IncDecExpr) {
                    var inc = (IncDecExpr) es.expr;
                    if (inc.target is VarRef && ((VarRef) inc.target).name == vname)
                        return inc.op == "++";
                }
                return !bce_expr_modifies (es.expr, vname);
            }
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                for (int i = 0; i < blk.statements.length; i++) {
                    if (!bce_stmt_only_inc (blk.statements[i], vname)) return false;
                }
                return true;
            }
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                return !bce_expr_modifies (ifs.condition, vname)
                    && bce_stmt_only_inc (ifs.then_body, vname)
                    && bce_stmt_only_inc (ifs.else_body, vname);
            }
            if (s is WhileStatement) {
                var ws = (WhileStatement) s;
                return !bce_expr_modifies (ws.condition, vname) && bce_stmt_only_inc (ws.body, vname);
            }
            if (s is DoWhileStatement) {
                var dw = (DoWhileStatement) s;
                return !bce_expr_modifies (dw.condition, vname) && bce_stmt_only_inc (dw.body, vname);
            }
            if (s is ForStatement) {
                var fs = (ForStatement) s;
                return bce_stmt_only_inc (fs.init, vname) && !bce_expr_modifies (fs.condition, vname)
                    && bce_stmt_only_inc (fs.step, vname) && bce_stmt_only_inc (fs.body, vname);
            }
            return !bce_stmt_modifies (s, vname);
        }

        private bool bce_try_push_cond (Expr? cond, Statement? body, string? init_var, int64 init_min) {
            if (!(cond is BinaryExpr)) return false;
            var cb = (BinaryExpr) cond;
            if (cb.op != "<" && cb.op != "<=") return false;
            if (!(cb.left is VarRef)) return false;
            string vname = ((VarRef) cb.left).name;
            int vi = lookup_var (vname);
            if (vi < 0) return false;
            int vv = var_vregs[vi];

            bool min_ok = (init_var != null && init_var == vname && init_min >= 0) || bce_has_nonneg (vv);
            if (!min_ok) return false;
            if (!bce_stmt_only_inc (body, vname)) return false;

            int extra = (cb.op == "<=") ? 1 : 0;
            int mc = -1;
            int mv = -1;
            int moff = 0;
            int marr = -1;
            if (cb.right is IntLiteral) {
                int64 mc64 = ((IntLiteral) cb.right).value + extra;
                if (mc64 < 0 || mc64 > 1073741824) return false;
                mc = (int) mc64;
            } else if (cb.right is VarRef) {
                string rname = ((VarRef) cb.right).name;
                if (bce_stmt_modifies (body, rname)) return false;
                int ri = lookup_var (rname);
                if (ri < 0) return false;
                mv = var_vregs[ri];
                moff = extra;
                for (int li = bce_len_alias_v.length - 1; li >= 0; li--) {
                    if (bce_len_alias_v[li] == mv) {
                        marr = bce_len_alias_arr[li];
                        break;
                    }
                }
            } else if (cb.right is BinaryExpr) {
                var rb = (BinaryExpr) cb.right;
                if ((rb.op == "+" || rb.op == "-") && rb.left is VarRef && rb.right is IntLiteral) {
                    string rname = ((VarRef) rb.left).name;
                    if (bce_stmt_modifies (body, rname)) return false;
                    int ri = lookup_var (rname);
                    if (ri < 0) return false;
                    mv = var_vregs[ri];
                    int64 rv = ((IntLiteral) rb.right).value;
                    if (rv < -1073741824 || rv > 1073741824) return false;
                    moff = ((rb.op == "+") ? (int) rv : (int) (-rv)) + extra;
                } else if ((rb.op == "+" || rb.op == "-") && rb.left is MemberAccessExpr && rb.right is IntLiteral) {
                    var ma = (MemberAccessExpr) rb.left;
                    if (ma.member == "length" && ma.target is VarRef) {
                        string aname = ((VarRef) ma.target).name;
                        if (bce_stmt_modifies (body, aname)) return false;
                        int ai = lookup_var (aname);
                        if (ai < 0) return false;
                        int64 rv = ((IntLiteral) rb.right).value;
                        if (rv < -1073741824 || rv > 1073741824) return false;
                        marr = var_vregs[ai];
                        moff = ((rb.op == "+") ? (int) rv : (int) (-rv)) + extra;
                    } else {
                        return false;
                    }
                } else {
                    return false;
                }
            } else if (cb.right is MemberAccessExpr) {
                var ma = (MemberAccessExpr) cb.right;
                if (ma.member == "length" && ma.target is VarRef) {
                    string aname = ((VarRef) ma.target).name;
                    if (bce_stmt_modifies (body, aname)) return false;
                    int ai = lookup_var (aname);
                    if (ai < 0) return false;
                    marr = var_vregs[ai];
                    moff = extra;
                } else {
                    return false;
                }
            } else {
                return false;
            }

            int bmin = (init_var != null && init_var == vname && init_min <= 1073741824) ? (int) init_min : 0;
            bce_bnd_vreg.add (vv);
            bce_bnd_min.add (bmin);
            bce_bnd_max_c.add (mc);
            bce_bnd_max_v.add (mv);
            bce_bnd_max_off.add (moff);
            bce_bnd_max_arr.add (marr);
            return true;
        }

        private void bce_pop_bnd () {
            int n = bce_bnd_vreg.length - 1;
            bce_bnd_vreg.length = n;
            bce_bnd_min.length = n;
            bce_bnd_max_c.length = n;
            bce_bnd_max_v.length = n;
            bce_bnd_max_off.length = n;
            bce_bnd_max_arr.length = n;
        }

        private void bce_try_push_requires (Expr? req, GenericArray<string> body_mod) {
            if (!(req is BinaryExpr)) return;
            var b = (BinaryExpr) req;
            if (b.op == "&&") {
                if (b.left is BinaryExpr && b.right is BinaryExpr) {
                    var bl = (BinaryExpr) b.left;
                    var br = (BinaryExpr) b.right;
                    string? nonneg_var = null;
                    if (bl.op == ">=" && bl.left is VarRef && bl.right is IntLiteral && ((IntLiteral) bl.right).value >= 0)
                        nonneg_var = ((VarRef) bl.left).name;
                    else if (bl.op == "<=" && bl.left is IntLiteral && ((IntLiteral) bl.left).value >= 0 && bl.right is VarRef)
                        nonneg_var = ((VarRef) bl.right).name;
                    if (nonneg_var != null && br.op == "<" && br.left is VarRef && ((VarRef) br.left).name == nonneg_var
                        && br.right is MemberAccessExpr) {
                        var ma = (MemberAccessExpr) br.right;
                        if (ma.member == "length" && ma.target is VarRef) {
                            string aname = ((VarRef) ma.target).name;
                            if (!Effects.holds (body_mod, aname) && !Effects.holds (body_mod, nonneg_var)) {
                                int vi = lookup_var (nonneg_var);
                                int ai = lookup_var (aname);
                                if (vi >= 0 && ai >= 0) {
                                    bce_bnd_vreg.add (var_vregs[vi]);
                                    bce_bnd_min.add (0);
                                    bce_bnd_max_c.add (-1);
                                    bce_bnd_max_v.add (-1);
                                    bce_bnd_max_off.add (0);
                                    bce_bnd_max_arr.add (var_vregs[ai]);
                                }
                            }
                        }
                    }
                }
                bce_try_push_requires (b.left, body_mod);
                bce_try_push_requires (b.right, body_mod);
            }
        }

        private bool bce_var_lt_var (int vv, int target_v, int64 k) {
            for (int i = bce_bnd_vreg.length - 1; i >= 0; i--) {
                if (bce_bnd_vreg[i] == vv && bce_bnd_min[i] >= 0
                    && bce_bnd_max_v[i] == target_v && k + bce_bnd_max_off[i] <= 0)
                    return true;
            }
            return false;
        }

        private bool bce_decompose_var_off (Expr e, out int vv, out int64 off) {
            vv = -1;
            off = 0;
            if (e is VarRef) {
                int idx = lookup_var (((VarRef) e).name);
                if (idx >= 0) { vv = var_vregs[idx]; return true; }
                return false;
            }
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                if ((b.op == "+" || b.op == "-") && b.left is VarRef && b.right is IntLiteral) {
                    int idx = lookup_var (((VarRef) b.left).name);
                    if (idx >= 0) {
                        vv = var_vregs[idx];
                        off = (b.op == "+") ? ((IntLiteral) b.right).value : -((IntLiteral) b.right).value;
                        return true;
                    }
                }
            }
            return false;
        }

        private bool bce_is_safe (int av, Expr idx_e) {
            if (!bounds_check) return true;
            int aidx = -1;
            for (int i = bce_arr_vregs.length - 1; i >= 0; i--) {
                if (bce_arr_vregs[i] == av) { aidx = i; break; }
            }
            if (idx_e is IntLiteral) {
                int64 k = ((IntLiteral) idx_e).value;
                return k >= 0 && aidx >= 0 && bce_arr_const[aidx] > k;
            }
            int iv = -1;
            int64 koff = 0;
            if (bce_decompose_var_off (idx_e, out iv, out koff) && koff >= 0 && koff <= 1073741824) {
                for (int i = bce_bnd_vreg.length - 1; i >= 0; i--) {
                    if (bce_bnd_vreg[i] != iv || bce_bnd_min[i] < 0) continue;
                    if (bce_bnd_max_arr[i] == av && koff + bce_bnd_max_off[i] <= 0)
                        return true;
                    if (aidx >= 0 && bce_arr_const[aidx] > 0 && bce_bnd_max_c[i] >= 0
                        && koff + bce_bnd_max_c[i] <= bce_arr_const[aidx])
                        return true;
                    if (aidx >= 0 && bce_arr_var[aidx] >= 0 && bce_bnd_max_v[i] == bce_arr_var[aidx]
                        && koff + bce_bnd_max_off[i] <= bce_arr_off[aidx])
                        return true;
                }
            }
            // Case 3: arr[r * n + c] where arr has length n * n (e.g. matmul_256)
            if (aidx >= 0 && bce_arr_ma[aidx] >= 0 && bce_arr_ma[aidx] == bce_arr_mb[aidx]
                && idx_e is BinaryExpr && ((BinaryExpr) idx_e).op == "+") {
                var b = (BinaryExpr) idx_e;
                int nv = bce_arr_ma[aidx];
                int rv = -1;
                if (b.left is BinaryExpr) {
                    var mb = (BinaryExpr) b.left;
                    if (mb.op == "*" && mb.left is VarRef && mb.right is VarRef) {
                        int i1 = lookup_var (((VarRef) mb.left).name);
                        int i2 = lookup_var (((VarRef) mb.right).name);
                        if (i1 >= 0 && i2 >= 0 && var_vregs[i2] == nv)
                            rv = var_vregs[i1];
                    }
                } else if (b.left is VarRef) {
                    int li = lookup_var (((VarRef) b.left).name);
                    if (li >= 0) {
                        int lv = var_vregs[li];
                        for (int mi = bce_mul_v.length - 1; mi >= 0; mi--) {
                            if (bce_mul_v[mi] == lv && bce_mul_b[mi] == nv) {
                                rv = bce_mul_a[mi];
                                break;
                            }
                        }
                    }
                }
                int cv = -1;
                int64 ck = 0;
                if (rv >= 0 && bce_decompose_var_off (b.right, out cv, out ck) && ck >= 0) {
                    if (bce_var_lt_var (rv, nv, 0) && bce_var_lt_var (cv, nv, ck))
                        return true;
                }
            }
            return false;
        }

        private static bool match_idx_plus_var (Expr e, string iv, out Expr? base_expr) {
            base_expr = null;
            if (e is VarRef && ((VarRef) e).name == iv)
                return true;
            if (e is BinaryExpr) {
                var b = (BinaryExpr) e;
                if (b.op != "+") return false;
                if (b.right is VarRef && ((VarRef) b.right).name == iv) {
                    base_expr = b.left;
                    return true;
                }
                if (b.left is VarRef && ((VarRef) b.left).name == iv) {
                    base_expr = b.right;
                    return true;
                }
            }
            return false;
        }

        private bool try_lower_simd_for (ForStatement fs) {
            if (!(fs.init is VarDeclStatement) || !(fs.condition is BinaryExpr) || fs.step == null || fs.body == null)
                return false;
            var vd = (VarDeclStatement) fs.init;
            if (vd.init == null || !(vd.init is IntLiteral) || ((IntLiteral) vd.init).value != 0)
                return false;
            string idx_name = vd.name;
            var cb = (BinaryExpr) fs.condition;
            if ((cb.op != "<" && cb.op != "<=") || !(cb.left is VarRef) || ((VarRef) cb.left).name != idx_name)
                return false;
            if (!bce_stmt_only_inc (fs.step, idx_name))
                return false;

            // Check for SIMD int32 AXPY: `for (int j = 0; j < n; j++) dst[off1 + j] += scalar * src[off2 + j];`
            if (cb.op == "<") {
                IndexAssignStatement? ax_ia = null;
                if (fs.body is IndexAssignStatement) {
                    ax_ia = (IndexAssignStatement) fs.body;
                } else if (fs.body is BlockStatement) {
                    var blk = (BlockStatement) fs.body;
                    if (blk.statements.length == 1 && blk.statements[0] is IndexAssignStatement)
                        ax_ia = (IndexAssignStatement) blk.statements[0];
                }
                if (ax_ia != null && (ax_ia.op == "+" || ax_ia.op == "+=") && ax_ia.target is VarRef && ax_ia.value is BinaryExpr) {
                    string dst_name = ((VarRef) ax_ia.target).name;
                    int di = lookup_var (dst_name);
                    var mul_e = (BinaryExpr) ax_ia.value;
                    if (di >= 0 && var_types[di] == ValaType.ARRAY && vreg_elem_known[var_vregs[di]]
                        && ElemLayout.stride (vreg_elem_kind[var_vregs[di]]) == 4
                        && ElemLayout.is_signed (vreg_elem_kind[var_vregs[di]])
                        && mul_e.op == "*") {
                        Expr? sc_e = null;
                        IndexExpr? src_ix = null;
                        if (mul_e.left is VarRef && mul_e.right is IndexExpr) {
                            sc_e = mul_e.left; src_ix = (IndexExpr) mul_e.right;
                        } else if (mul_e.right is VarRef && mul_e.left is IndexExpr) {
                            sc_e = mul_e.right; src_ix = (IndexExpr) mul_e.left;
                        }
                        if (sc_e != null && src_ix != null && src_ix.target is VarRef) {
                            string sc_name = ((VarRef) sc_e).name;
                            string src_name = ((VarRef) src_ix.target).name;
                            int sci = lookup_var (sc_name);
                            int si = lookup_var (src_name);
                            Expr? dst_off_e = null;
                            Expr? src_off_e = null;
                            if (sci >= 0 && var_types[sci] == ValaType.INT && sc_name != idx_name
                                && si >= 0 && var_types[si] == ValaType.ARRAY && src_name != dst_name
                                && vreg_elem_known[var_vregs[si]]
                                && ElemLayout.stride (vreg_elem_kind[var_vregs[si]]) == 4
                                && ElemLayout.is_signed (vreg_elem_kind[var_vregs[si]])
                                && match_idx_plus_var (ax_ia.index, idx_name, out dst_off_e)
                                && match_idx_plus_var (src_ix.index, idx_name, out src_off_e)) {
                                int cnt_v = lower_expr (cb.right);
                                int dst_off_v = (dst_off_e != null) ? lower_expr (dst_off_e) : new_vreg ();
                                if (dst_off_e == null)
                                    emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = dst_off_v, imm = 0 });
                                int src_off_v = (src_off_e != null) ? lower_expr (src_off_e) : new_vreg ();
                                if (src_off_e == null)
                                    emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = src_off_v, imm = 0 });
                                emit_ir (new IRInst () {
                                    op = IROp.SIMD_ARR_AXPY,
                                    dst = -1,
                                    lhs = var_vregs[di],
                                    rhs = var_vregs[si],
                                    aux1 = dst_off_v,
                                    aux2 = src_off_v,
                                    aux3 = var_vregs[sci],
                                    aux4 = cnt_v
                                });
                                return true;
                            }
                        }
                    }
                }
            }

            int arr_v = -1;
            string arr_name = "";
            int arr_stride = 8;
            int fill_cnt_v = -1;
            if (cb.op == "<" && cb.right is MemberAccessExpr) {
                var ma = (MemberAccessExpr) cb.right;
                if (ma.member == "length" && ma.target is VarRef) {
                    arr_name = ((VarRef) ma.target).name;
                    int ai = lookup_var (arr_name);
                    if (ai >= 0 && var_types[ai] == ValaType.ARRAY) {
                        arr_v = var_vregs[ai];
                        arr_stride = ElemLayout.stride (ElemLayout.kind (var_tnames[ai]));
                    }
                }
            } else if (cb.op == "<" && cb.right is VarRef) {
                string rname = ((VarRef) cb.right).name;
                int ri = lookup_var (rname);
                if (ri >= 0) {
                    int rv = var_vregs[ri];
                    for (int li = bce_len_alias_v.length - 1; li >= 0; li--) {
                        if (bce_len_alias_v[li] == rv) {
                            arr_v = bce_len_alias_arr[li];
                            break;
                        }
                    }
                    if (arr_v >= 0) {
                        for (int vi = var_vregs.length - 1; vi >= 0; vi--) {
                            if (var_vregs[vi] == arr_v) {
                                arr_name = var_names[vi];
                                arr_stride = ElemLayout.stride (ElemLayout.kind (var_tnames[vi]));
                                break;
                            }
                        }
                    }
                }
            }
            if (arr_v < 0 && cb.op == "<=" && cb.right is VarRef) {
                IndexAssignStatement? fia = null;
                if (fs.body is IndexAssignStatement) {
                    fia = (IndexAssignStatement) fs.body;
                } else if (fs.body is BlockStatement) {
                    var blk = (BlockStatement) fs.body;
                    if (blk.statements.length == 1 && blk.statements[0] is IndexAssignStatement)
                        fia = (IndexAssignStatement) blk.statements[0];
                }
                if (fia != null && fia.op == "=" && fia.target is VarRef
                    && fia.index is VarRef && ((VarRef) fia.index).name == idx_name) {
                    string an = ((VarRef) fia.target).name;
                    int ai = lookup_var (an);
                    if (ai >= 0 && var_types[ai] == ValaType.ARRAY && bce_is_safe (var_vregs[ai], cb.right)) {
                        arr_name = an;
                        arr_v = var_vregs[ai];
                        arr_stride = ElemLayout.stride (ElemLayout.kind (var_tnames[ai]));
                        int lv = lower_expr (cb.right);
                        fill_cnt_v = new_vreg ();
                        emit_ir (new IRInst () { op = IROp.BIN_IMM, sop = "+", dst = fill_cnt_v, lhs = lv, imm = 1 });
                    }
                }
            }
            if (arr_v < 0) return false;

            // Check for SIMD array copy (`dst[i] = src[i]`) or fill (`dst[i] = val`).
            IndexAssignStatement? ia = null;
            if (fs.body is IndexAssignStatement) {
                ia = (IndexAssignStatement) fs.body;
            } else if (fs.body is BlockStatement) {
                var blk = (BlockStatement) fs.body;
                if (blk.statements.length == 1 && blk.statements[0] is IndexAssignStatement)
                    ia = (IndexAssignStatement) blk.statements[0];
            }
            if (ia != null && ia.op == "=" && ia.target is VarRef && ((VarRef) ia.target).name == arr_name
                && ia.index is VarRef && ((VarRef) ia.index).name == idx_name) {
                if (ia.value is IndexExpr) {
                    var ix = (IndexExpr) ia.value;
                    if (ix.target is VarRef && ix.index is VarRef && ((VarRef) ix.index).name == idx_name) {
                        int si2 = lookup_var (((VarRef) ix.target).name);
                        if (si2 >= 0 && var_types[si2] == ValaType.ARRAY) {
                            int src_stride = ElemLayout.stride (ElemLayout.kind (var_tnames[si2]));
                            if (src_stride == arr_stride && fill_cnt_v < 0
                                && ElemLayout.is_scalar_unmanaged (var_tnames[si2])
                                && (arr_v >= 0 && ElemLayout.is_scalar_unmanaged (arr_name != "" ? var_tnames[lookup_var (arr_name)] : ""))) {
                                emit_ir (new IRInst () {
                                    op = IROp.SIMD_ARR_COPY,
                                    dst = -1,
                                    lhs = arr_v,
                                    rhs = var_vregs[si2],
                                    imm = arr_stride
                                });
                                return true;
                            }
                        }
                    }
                } else if (ia.value is BinaryExpr && (arr_stride == 1 || arr_stride == 2 || arr_stride == 4)
                           && fill_cnt_v < 0 && cb.op == "<") {
                    var vb = (BinaryExpr) ia.value;
                    if ((vb.op == "+" || vb.op == "-" || vb.op == "&" || vb.op == "|" || vb.op == "^"
                         || (vb.op == "*" && (arr_stride == 2 || arr_stride == 4)))
                        && vb.left is IndexExpr && vb.right is IndexExpr) {
                        var ix1 = (IndexExpr) vb.left;
                        var ix2 = (IndexExpr) vb.right;
                        if (ix1.target is VarRef && ix2.target is VarRef
                            && ix1.index is VarRef && ix2.index is VarRef
                            && ((VarRef) ix1.index).name == idx_name
                            && ((VarRef) ix2.index).name == idx_name) {
                            string a_name = ((VarRef) ix1.target).name;
                            string b_name = ((VarRef) ix2.target).name;
                            int ai1 = lookup_var (a_name);
                            int ai2 = lookup_var (b_name);
                            int di2 = lookup_var (arr_name);
                            if (ai1 >= 0 && ai2 >= 0 && di2 >= 0
                                && var_types[ai1] == ValaType.ARRAY && var_types[ai2] == ValaType.ARRAY
                                && ElemLayout.kind (var_tnames[ai1]) == ElemLayout.kind (var_tnames[di2])
                                && ElemLayout.kind (var_tnames[ai2]) == ElemLayout.kind (var_tnames[di2])
                                && ElemLayout.is_scalar_unmanaged (var_tnames[di2])
                                && arr_name != a_name && arr_name != b_name) {
                                int cnt_v = -1;
                                if (!(cb.right is MemberAccessExpr
                                      && ((MemberAccessExpr) cb.right).member == "length"
                                      && ((MemberAccessExpr) cb.right).target is VarRef
                                      && ((VarRef) ((MemberAccessExpr) cb.right).target).name == arr_name)) {
                                    cnt_v = lower_expr (cb.right);
                                }
                                emit_ir (new IRInst () {
                                    op = IROp.SIMD_ARR_BINOP,
                                    sop = vb.op,
                                    dst = -1,
                                    lhs = arr_v,
                                    rhs = var_vregs[ai1],
                                    aux1 = var_vregs[ai2],
                                    aux2 = cnt_v,
                                    imm = arr_stride
                                });
                                return true;
                            }
                        }
                    }
                } else if (arr_stride == 1 || arr_stride == 2 || arr_stride == 4 || arr_stride == 8) {
                    int val_v = -1;
                    if (ia.value is IntLiteral) {
                        val_v = lower_expr (ia.value);
                    } else if (ia.value is VarRef && ((VarRef) ia.value).name != idx_name) {
                        int vi2 = lookup_var (((VarRef) ia.value).name);
                        if (vi2 >= 0 && var_types[vi2] == ValaType.INT)
                            val_v = var_vregs[vi2];
                    }
                    if (val_v >= 0 && ElemLayout.is_scalar_unmanaged (var_tnames[lookup_var (arr_name)])) {
                        emit_ir (new IRInst () {
                            op = IROp.SIMD_ARR_FILL,
                            dst = -1,
                            lhs = arr_v,
                            rhs = val_v,
                            aux1 = fill_cnt_v,
                            imm = arr_stride
                        });
                        return true;
                    }
                }
            }
            if (ia != null && (ia.op == "+=" || ia.op == "-=") && ia.target is VarRef
                && ((VarRef) ia.target).name == arr_name
                && ia.index is VarRef && ((VarRef) ia.index).name == idx_name
                && (arr_stride == 1 || arr_stride == 2 || arr_stride == 4)
                && fill_cnt_v < 0 && cb.op == "<" && ia.value is IndexExpr) {
                var ix2 = (IndexExpr) ia.value;
                if (ix2.target is VarRef && ix2.index is VarRef && ((VarRef) ix2.index).name == idx_name) {
                    string b_name = ((VarRef) ix2.target).name;
                    int ai2 = lookup_var (b_name);
                    int di2 = lookup_var (arr_name);
                    if (ai2 >= 0 && di2 >= 0 && var_types[ai2] == ValaType.ARRAY
                        && ElemLayout.kind (var_tnames[ai2]) == ElemLayout.kind (var_tnames[di2])
                        && ElemLayout.is_scalar_unmanaged (var_tnames[di2])
                        && arr_name != b_name) {
                        int cnt_v = -1;
                        if (!(cb.right is MemberAccessExpr
                              && ((MemberAccessExpr) cb.right).member == "length"
                              && ((MemberAccessExpr) cb.right).target is VarRef
                              && ((VarRef) ((MemberAccessExpr) cb.right).target).name == arr_name)) {
                            cnt_v = lower_expr (cb.right);
                        }
                        emit_ir (new IRInst () {
                            op = IROp.SIMD_ARR_BINOP,
                            sop = (ia.op == "+=") ? "+" : "-",
                            dst = -1,
                            lhs = arr_v,
                            rhs = arr_v,
                            aux1 = var_vregs[ai2],
                            aux2 = cnt_v,
                            imm = arr_stride
                        });
                        return true;
                    }
                }
            }
            int red_kind = (arr_name != "") ? ElemLayout.kind (var_tnames[lookup_var (arr_name)]) : ElemLayout.SLOT;
            if (red_kind != ElemLayout.SLOT && red_kind != ElemLayout.U8 && red_kind != ElemLayout.I16
                && red_kind != ElemLayout.I32 && red_kind != ElemLayout.U32)
                return false;

            AssignStatement? asg = null;
            string? elem_name = null;
            if (fs.body is AssignStatement) {
                asg = (AssignStatement) fs.body;
            } else if (fs.body is BlockStatement) {
                var blk = (BlockStatement) fs.body;
                if (blk.statements.length == 1 && blk.statements[0] is AssignStatement) {
                    asg = (AssignStatement) blk.statements[0];
                } else if (blk.statements.length == 2
                           && blk.statements[0] is VarDeclStatement
                           && blk.statements[1] is AssignStatement) {
                    var evd = (VarDeclStatement) blk.statements[0];
                    if (evd.init is IndexExpr) {
                        var ix = (IndexExpr) evd.init;
                        if (ix.target is VarRef && ((VarRef) ix.target).name == arr_name
                            && ix.index is VarRef && ((VarRef) ix.index).name == idx_name) {
                            elem_name = evd.name;
                            asg = (AssignStatement) blk.statements[1];
                        }
                    }
                }
            }
            if (asg == null || !(asg.value is BinaryExpr)) return false;
            string s_name = asg.name;
            if (s_name == idx_name || s_name == arr_name || (elem_name != null && s_name == elem_name))
                return false;
            int si = lookup_var (s_name);
            if (si < 0 || var_types[si] != ValaType.INT) return false;
            string stn = var_tnames[si];
            if (stn != "" && stn != "int" && stn != "int64") return false;
            int sv = var_vregs[si];

            var ab = (BinaryExpr) asg.value;
            if (red_kind != ElemLayout.SLOT && ab.op != "+")
                return false;
            if (ab.op != "+" && ab.op != "^" && ab.op != "|" && ab.op != "&")
                return false;

            Expr? other = null;
            if (ab.left is VarRef && ((VarRef) ab.left).name == s_name)
                other = ab.right;
            else if (ab.right is VarRef && ((VarRef) ab.right).name == s_name)
                other = ab.left;
            else
                return false;

            if (elem_name != null) {
                if (!(other is VarRef) || ((VarRef) other).name != elem_name)
                    return false;
            } else {
                if (!(other is IndexExpr)) return false;
                var ix = (IndexExpr) other;
                if (!(ix.target is VarRef) || ((VarRef) ix.target).name != arr_name
                    || !(ix.index is VarRef) || ((VarRef) ix.index).name != idx_name)
                    return false;
            }

            emit_ir (new IRInst () {
                op = IROp.SIMD_ARR_REDUCE,
                sop = ab.op,
                dst = sv,
                lhs = arr_v,
                rhs = sv,
                imm = arr_stride,
                is_unsigned = (red_kind == ElemLayout.U8 || red_kind == ElemLayout.U32)
            });
            return true;
        }

        private void lower_stmt (Statement? s) {
            if (s == null) return;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                int mark = var_names.length;
                for (int i = 0; i < blk.statements.length; i++)
                    lower_stmt (blk.statements[i]);
                pop_vars_lower (mark);
                return;
            }
            if (s is VarDeclStatement) {
                var d = (VarDeclStatement) s;
                ValaType vt = d.decl_type;
                string tn = d.decl_type_name;
                if (d.infer_type) {
                    if (d.init is ArrayNewExpr) {
                        var ane = (ArrayNewExpr) d.init;
                        vt = ValaType.ARRAY;
                        tn = ane.elem_type_name;
                    } else if (d.init is ClassNewExpr) {
                        var cn = (ClassNewExpr) d.init;
                        vt = ValaType.CLASS;
                        tn = cn.class_name;
                    } else if (d.init is BoolLiteral) { vt = ValaType.BOOL; tn = "bool"; }
                    else if (d.init is FloatLiteral) {
                        bool f32 = ((FloatLiteral) d.init).is_float32;
                        vt = f32 ? ValaType.FLOAT : ValaType.DOUBLE;
                        tn = f32 ? "float" : "double";
                    } else if (d.init is VarRef) {
                        int svi = lookup_var (((VarRef) d.init).name);
                        if (svi >= 0) { vt = var_types[svi]; tn = var_tnames[svi]; }
                        else { vt = ValaType.INT; tn = "int64"; }
                    } else if (d.init is CallExpr) {
                        unowned var cf = program.find (((CallExpr) d.init).callee);
                        if (cf != null && cf.return_type == ValaType.CLASS) {
                            vt = ValaType.CLASS; tn = cf.return_type_name;
                        } else if (cf != null && cf.return_type == ValaType.ARRAY) {
                            vt = ValaType.ARRAY; tn = cf.return_type_name;
                        } else if (cf != null && cf.return_type == ValaType.BOOL) {
                            vt = ValaType.BOOL; tn = "bool";
                        } else if (cf != null && cf.return_type == ValaType.FLOAT) {
                            vt = ValaType.FLOAT; tn = "float";
                        } else if (cf != null && cf.return_type == ValaType.DOUBLE) {
                            vt = ValaType.DOUBLE; tn = "double";
                        } else if (cf != null && cf.return_type == ValaType.INT) {
                            vt = ValaType.INT; tn = cf.return_type_name;
                        } else { vt = ValaType.INT; tn = "int64"; }
                    } else if (d.init is MethodCallExpr) {
                        var mc = (MethodCallExpr) d.init;
                        int mvi = lookup_var (((VarRef) mc.target).name);
                        unowned var mcd = program.find_class (var_tnames[mvi]);
                        unowned var mf = find_class_method (mcd, mc.method_name);
                        if (mf != null && mf.return_type == ValaType.CLASS) {
                            vt = ValaType.CLASS; tn = mf.return_type_name;
                        } else if (mf != null && mf.return_type == ValaType.ARRAY) {
                            vt = ValaType.ARRAY; tn = mf.return_type_name;
                        } else { vt = ValaType.INT; tn = "int64"; }
                    } else { vt = ValaType.INT; tn = "int64"; }
                }
                bool is_arr = (vt == ValaType.ARRAY) || (d.init is ArrayNewExpr);
                bool is_cls = (vt == ValaType.CLASS);
                bool is_u = is_unsigned_name (tn);
                bool is_u32 = !is_arr && !is_cls && (tn == "uint32" || tn == "uint");
                int pre_iv = -1;
                if (d.infer_type && !is_arr && !is_cls && d.init != null) {
                    pre_iv = lower_expr (d.init);
                    if (vreg_is_fp[pre_iv]) {
                        bool f32 = vreg_is_f32[pre_iv];
                        vt = f32 ? ValaType.FLOAT : ValaType.DOUBLE;
                        tn = f32 ? "float" : "double";
                    }
                }
                bool is_fp = (vt == ValaType.FLOAT || vt == ValaType.DOUBLE);
                bool is_f32 = (vt == ValaType.FLOAT);
                int v = new_vreg (is_arr, is_u, is_u32, is_fp, is_f32);
                if (is_arr && !d.is_unowned)
                    arr_locals.add (v);
                if (is_cls && !d.is_unowned) {
                    ref_locals.add (v);
                    var b0 = blocks[0].insts;
                    var z_ins = new IRInst () { op = IROp.MOV_IMM, dst = v, imm = 0 };
                    b0.add (z_ins);
                    for (int bi = b0.length - 1; bi > 0; bi--)
                        b0[bi] = b0[bi - 1];
                    b0[0] = z_ins;
                }
                if (is_arr) {
                    set_elem_kind (v, arr_kind_of_init (tn, d.init));
                    vreg_arr_fp[v] = arr_fp_of_name (tn);
                }
                if (d.init != null) {
                    int iv = (pre_iv >= 0) ? pre_iv : lower_expr (d.init);
                    if (is_fp) {
                        iv = coerce_vreg (iv, true, is_f32);
                        emit_ir (new IRInst () { op = IROp.MOV, dst = v, lhs = iv });
                    } else if (!is_arr && !is_cls) {
                        emit_narrow_or_mov (v, iv, tn);
                    } else {
                        emit_ir (new IRInst () { op = IROp.MOV, dst = v, lhs = iv });
                    }
                } else {
                    if (is_fp)
                        emit_ir (new IRInst () { op = IROp.FP_IMM, dst = v, imm = 0, is_32bit = is_f32 });
                    else
                        emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = v, imm = 0 });
                }
                var_names.add (d.name);
                var_vregs.add (v);
                var_types.add (is_arr ? ValaType.ARRAY : vt);
                var_tnames.add (tn);
                push_var_meta (d.line, d.column, false);
                if (d.init is ArrayNewExpr) {
                    bce_record_arr (v, ((ArrayNewExpr) d.init).length_expr);
                } else if (d.init is MemberAccessExpr) {
                    var ma_d = (MemberAccessExpr) d.init;
                    if (ma_d.member == "length" && ma_d.target is VarRef) {
                        int ai_d = lookup_var (((VarRef) ma_d.target).name);
                        if (ai_d >= 0 && var_types[ai_d] == ValaType.ARRAY) {
                            bce_len_alias_v.add (v);
                            bce_len_alias_arr.add (var_vregs[ai_d]);
                        }
                    }
                    bce_set_nonneg (v, true);
                } else if (d.init == null || (d.init is IntLiteral && ((IntLiteral) d.init).value >= 0) || is_u) {
                    bce_set_nonneg (v, true);
                } else if (d.init is BinaryExpr) {
                    var db = (BinaryExpr) d.init;
                    if (db.op == "*" && db.left is VarRef && db.right is VarRef) {
                        int i1 = lookup_var (((VarRef) db.left).name);
                        int i2 = lookup_var (((VarRef) db.right).name);
                        if (i1 >= 0 && i2 >= 0) {
                            bce_mul_v.add (v);
                            bce_mul_a.add (var_vregs[i1]);
                            bce_mul_b.add (var_vregs[i2]);
                        }
                    }
                }
                return;
            }
            if (s is AssignStatement) {
                var a = (AssignStatement) s;
                int vi = lookup_var (a.name);
                if (vi < 0) {
                    if (cur_owner_class != "") {
                        unowned var ocd = program.find_class (cur_owner_class);
                        ClassField? fld = null;
                        int off = (ocd != null) ? class_field_offset_bytes (ocd, a.name, out fld) : -1;
                        if (off >= 0 && fld != null) {
                            int this_v = var_vregs[lookup_var ("this")];
                            int rv = lower_expr (a.value);
                            if (fld.field_type == ValaType.FLOAT || fld.field_type == ValaType.DOUBLE)
                                rv = coerce_vreg (rv, true, fld.field_type == ValaType.FLOAT);
                            emit_ir (new IRInst () {
                                op = IROp.FLD_STORE, dst = this_v, lhs = rv, imm = off,
                                sop = "=", bounds_check = false
                            });
                            return;
                        }
                    }
                    int gi = lookup_scalar_global (a.name);
                    if (gi >= 0) {
                        int rv = lower_expr (a.value);
                        var gt = global_types[gi];
                        if (gt == ValaType.FLOAT || gt == ValaType.DOUBLE) {
                            rv = coerce_vreg (rv, true, gt == ValaType.FLOAT);
                        } else {
                            string gtn = global_type_names[gi];
                            if (narrow_sop_for (gtn) != "") {
                                int nv = new_vreg (false, is_unsigned_name (gtn), (gtn == "uint32" || gtn == "uint"));
                                emit_narrow_or_mov (nv, rv, gtn);
                                rv = nv;
                            }
                        }
                        emit_ir (new IRInst () { op = IROp.GLB_STORE, lhs = rv, imm = gi });
                    }
                    return;
                }
                int v = var_vregs[vi];
                int rv = lower_expr (a.value);
                string tname = var_tnames[vi];
                if (vreg_is_fp[v]) {
                    rv = coerce_vreg (rv, true, vreg_is_f32[v]);
                    emit_ir (new IRInst () { op = IROp.MOV, dst = v, lhs = rv });
                } else {
                    emit_narrow_or_mov (v, rv, tname);
                }
                bce_invalidate_var (v);
                bool keep_nonneg = false;
                if (a.value is IntLiteral && ((IntLiteral) a.value).value >= 0) {
                    keep_nonneg = true;
                } else if (a.value is BinaryExpr) {
                    var ab = (BinaryExpr) a.value;
                    if (ab.op == "+" && ab.left is VarRef && ((VarRef) ab.left).name == a.name
                        && ab.right is IntLiteral && ((IntLiteral) ab.right).value >= 0
                        && bce_has_nonneg (v)) {
                        keep_nonneg = true;
                    } else if (ab.op == "*" && ab.left is VarRef && ab.right is VarRef) {
                        int i1 = lookup_var (((VarRef) ab.left).name);
                        int i2 = lookup_var (((VarRef) ab.right).name);
                        if (i1 >= 0 && i2 >= 0) {
                            bce_mul_v.add (v);
                            bce_mul_a.add (var_vregs[i1]);
                            bce_mul_b.add (var_vregs[i2]);
                        }
                    }
                }
                bce_set_nonneg (v, keep_nonneg);
                return;
            }
            if (s is FieldAssignStatement) {
                var fa = (FieldAssignStatement) s;
                string tname = ((VarRef) fa.target).name;
                int vi = lookup_var (tname);
                int tv = var_vregs[vi];
                unowned var cd = program.find_class (var_tnames[vi]);
                ClassField? fld = null;
                int off = class_field_offset_bytes (cd, fa.field_name, out fld);
                int vv = lower_expr (fa.value);
                if (fld != null && (fld.field_type == ValaType.FLOAT || fld.field_type == ValaType.DOUBLE))
                    vv = coerce_vreg (vv, true, fld.field_type == ValaType.FLOAT);
                emit_ir (new IRInst () {
                    op = IROp.FLD_STORE, dst = tv, lhs = vv, imm = off,
                    sop = fa.op, bounds_check = (tname != "this")
                });
                return;
            }
            if (s is IndexAssignStatement) {
                var ia = (IndexAssignStatement) s;
                int av = var_vregs[lookup_var (((VarRef) ia.target).name)];
                if (!vreg_elem_known[av]) { unsupported_layout = true; return; }
                int iv = lower_expr (ia.index);
                int vv = lower_expr (ia.value);
                if (vreg_arr_fp[av] > 0)
                    vv = coerce_vreg (vv, true, vreg_arr_fp[av] == 1);
                bool bc = !bce_is_safe (av, ia.index);
                emit_ir (new IRInst () {
                    op = IROp.ARR_STORE, dst = av, lhs = iv, rhs = vv,
                    sop = ia.op, bounds_check = bc
                });
                return;
            }
            if (s is ReturnStatement) {
                var r = (ReturnStatement) s;
                if (inline_ret_bb >= 0) {
                    if (r.value != null) {
                        int rv = lower_expr (r.value);
                        if (vreg_is_fp[inline_ret_dst])
                            rv = coerce_vreg (rv, true, vreg_is_f32[inline_ret_dst]);
                        emit_ir (new IRInst () { op = IROp.MOV, dst = inline_ret_dst, lhs = rv });
                    }
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = inline_ret_bb });
                    blocks[cur_bb].succs.add (inline_ret_bb);
                    return;
                }
                if (r.value != null && arr_locals.length == 0 && ref_locals.length == 0) {
                    if (r.value is CallExpr) {
                        var c = (CallExpr) r.value;
                        if (c.callee == cur_fn_name && c.args.length == cur_nparams && tre_loop_bb >= 0) {
                            var ins = new IRInst () { op = IROp.TRE_JUMP, target_bb = tre_loop_bb };
                            for (int i = 0; i < c.args.length; i++)
                                ins.args.add (lower_expr (c.args[i]));
                            emit_ir (ins);
                            blocks[cur_bb].succs.add (tre_loop_bb);
                            return;
                        }
                        if (tre_acc_vreg < 0 && c.callee != cur_fn_name && program.find (c.callee) != null && c.args.length <= 6) {
                            var ins = new IRInst () { op = IROp.TAIL_CALL, str_val = c.callee };
                            for (int i = 0; i < c.args.length; i++)
                                ins.args.add (lower_expr (c.args[i]));
                            emit_ir (ins);
                            return;
                        }
                    }
                    if (tre_acc_vreg >= 0 && r.value is BinaryExpr) {
                        var b = (BinaryExpr) r.value;
                        if (b.op == "+" && b.right is CallExpr) {
                            var c = (CallExpr) b.right;
                            if (c.callee == cur_fn_name && c.args.length == cur_nparams && tre_loop_bb >= 0) {
                                int lv = lower_expr (b.left);
                                emit_ir (new IRInst () { op = IROp.BIN, sop = "+", dst = tre_acc_vreg, lhs = tre_acc_vreg, rhs = lv });
                                var ins = new IRInst () { op = IROp.TRE_JUMP, target_bb = tre_loop_bb };
                                for (int i = 0; i < c.args.length; i++)
                                    ins.args.add (lower_expr (c.args[i]));
                                emit_ir (ins);
                                blocks[cur_bb].succs.add (tre_loop_bb);
                                return;
                            }
                        }
                    }
                }
                if (r.value != null) {
                    int rv = lower_expr (r.value);
                    if (cur_fn != null && (cur_fn.return_type == ValaType.FLOAT || cur_fn.return_type == ValaType.DOUBLE))
                        rv = coerce_vreg (rv, true, cur_fn.return_type == ValaType.FLOAT);
                    if (tre_acc_vreg >= 0) {
                        int sum_v = new_vreg ();
                        emit_ir (new IRInst () { op = IROp.BIN, sop = "+", dst = sum_v, lhs = rv, rhs = tre_acc_vreg });
                        rv = sum_v;
                    }
                    emit_ir (new IRInst () { op = IROp.RET, lhs = rv });
                } else {
                    emit_ir (new IRInst () { op = IROp.RET_VOID });
                }
                return;
            }
            if (s is ExprStatement) {
                var ex = ((ExprStatement) s).expr;
                if (ex is IncDecExpr)
                    lower_inc_dec ((IncDecExpr) ex, false);
                else
                    lower_expr (ex);
                return;
            }
            if (s is PrintStatement) {
                var p = (PrintStatement) s;
                if (p.value is StringLiteral) {
                    emit_ir (new IRInst () { op = IROp.PRINT_STR, str_val = ((StringLiteral) p.value).value });
                } else if (p.value is TemplateExpr) {
                    var te = (TemplateExpr) p.value;
                    for (int i = 0; i < te.parts.length; i++) {
                        var pt = te.parts[i];
                        if (pt is StringLiteral) {
                            emit_ir (new IRInst () { op = IROp.PRINT_STR, str_val = ((StringLiteral) pt).value });
                        } else {
                            int pv = lower_expr (pt);
                            emit_ir (new IRInst () { op = IROp.PRINT_INT, lhs = pv });
                        }
                    }
                }
                return;
            }
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                if (ifs.else_body == null && ifs.condition is BinaryExpr) {
                    var cb = (BinaryExpr) ifs.condition;
                    bool is_cmp = (cb.op == "==" || cb.op == "!=" || cb.op == "<"
                                   || cb.op == "<=" || cb.op == ">" || cb.op == ">=");
                    AssignStatement? asg = null;
                    if (is_cmp) {
                        if (ifs.then_body is AssignStatement) {
                            asg = (AssignStatement) ifs.then_body;
                        } else if (ifs.then_body is BlockStatement) {
                            var blk = (BlockStatement) ifs.then_body;
                            if (blk.statements.length == 1 && blk.statements[0] is AssignStatement)
                                asg = (AssignStatement) blk.statements[0];
                        }
                    }
                    if (asg != null && asg.value is BinaryExpr) {
                        var ab = (BinaryExpr) asg.value;
                        if ((ab.op == "+" || ab.op == "-") && ab.left is VarRef
                            && ((VarRef) ab.left).name == asg.name && ab.right is IntLiteral) {
                            int tv = lookup_var (asg.name);
                            int64 k = ((IntLiteral) ab.right).value;
                            if (tv >= 0 && !vreg_is_arr[tv] && k >= int32.MIN && k <= int32.MAX) {
                                int cv = lower_expr (ifs.condition);
                                int delta = cv;
                                if (k != 1) {
                                    delta = new_vreg ();
                                    emit_ir (new IRInst () { op = IROp.BIN_IMM, sop = "*", dst = delta, lhs = cv, imm = k });
                                }
                                emit_ir (new IRInst () { op = IROp.BIN, sop = ab.op, dst = tv, lhs = tv, rhs = delta });
                                return;
                            }
                        }
                    }
                }
                int bb_then = new_bb ();
                int bb_else = (ifs.else_body != null) ? new_bb () : -1;
                int bb_end = new_bb ();
                int f_target = (bb_else >= 0) ? bb_else : bb_end;
                lower_cond_jump_false (ifs.condition, f_target, bb_then);

                cur_bb = bb_then;
                lower_stmt (ifs.then_body);
                if (!bb_ends_with_term (cur_bb)) {
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_end });
                    blocks[cur_bb].succs.add (bb_end);
                }
                if (bb_else >= 0) {
                    cur_bb = bb_else;
                    lower_stmt (ifs.else_body);
                    if (!bb_ends_with_term (cur_bb)) {
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_end });
                        blocks[cur_bb].succs.add (bb_end);
                    }
                }
                cur_bb = bb_end;
                return;
            }
            if (s is WhileStatement) {
                var ws = (WhileStatement) s;
                if (try_lower_unswitched_loop (ws, ws.body))
                    return;
                if (ws.condition is BoolLiteral && ((BoolLiteral) ws.condition).value) {
                    int bb_body = new_bb ();
                    int bb_end = new_bb ();
                    if (cur_bb + 1 != bb_body)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_body });
                    blocks[cur_bb].succs.add (bb_body);

                    int old_w = loop_weight;
                    if (loop_weight < 1000) loop_weight *= 10;

                    break_bbs.add (bb_end);
                    continue_bbs.add (bb_body);
                    cur_bb = bb_body;
                    lower_stmt (ws.body);
                    if (!bb_ends_with_term (cur_bb)) {
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_body });
                        blocks[cur_bb].succs.add (bb_body);
                    }
                    break_bbs.length = break_bbs.length - 1;
                    continue_bbs.length = continue_bbs.length - 1;
                    loop_weight = old_w;
                    cur_bb = bb_end;
                    return;
                }
                int bb_body = new_bb ();
                int bb_cond = new_bb ();
                int bb_end = new_bb ();
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                blocks[cur_bb].succs.add (bb_cond);

                int old_w = loop_weight;
                if (loop_weight < 1000) loop_weight *= 10;

                break_bbs.add (bb_end);
                continue_bbs.add (bb_cond);
                cur_bb = bb_body;
                bool pushed_w = bce_try_push_cond (ws.condition, ws.body, null, 0);
                lower_stmt (ws.body);
                if (pushed_w) bce_pop_bnd ();
                if (!bb_ends_with_term (cur_bb)) {
                    if (cur_bb + 1 != bb_cond)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                    blocks[cur_bb].succs.add (bb_cond);
                }
                cur_bb = bb_cond;
                lower_cond_jump_true (ws.condition, bb_body, bb_end);

                break_bbs.length = break_bbs.length - 1;
                continue_bbs.length = continue_bbs.length - 1;
                loop_weight = old_w;
                cur_bb = bb_end;
                return;
            }
            if (s is DoWhileStatement) {
                var dw = (DoWhileStatement) s;
                int bb_body = new_bb ();
                int bb_cond = new_bb ();
                int bb_end = new_bb ();
                if (cur_bb + 1 != bb_body)
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_body });
                blocks[cur_bb].succs.add (bb_body);

                int old_w = loop_weight;
                if (loop_weight < 1000) loop_weight *= 10;

                break_bbs.add (bb_end);
                continue_bbs.add (bb_cond);
                cur_bb = bb_body;
                lower_stmt (dw.body);
                if (!bb_ends_with_term (cur_bb)) {
                    if (cur_bb + 1 != bb_cond)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                    blocks[cur_bb].succs.add (bb_cond);
                }
                cur_bb = bb_cond;
                lower_cond_jump_true (dw.condition, bb_body, bb_end);

                break_bbs.length = break_bbs.length - 1;
                continue_bbs.length = continue_bbs.length - 1;
                loop_weight = old_w;
                cur_bb = bb_end;
                return;
            }
            if (s is ForStatement) {
                var fs = (ForStatement) s;
                if (try_lower_simd_for (fs))
                    return;
                if (try_lower_unswitched_loop (fs, fs.body))
                    return;
                int mark = var_names.length;
                if (fs.init != null)
                    lower_stmt (fs.init);
                string? init_v = null;
                int64 init_min = 0;
                if (fs.init is VarDeclStatement) {
                    var fvd = (VarDeclStatement) fs.init;
                    if (fvd.init == null) {
                        init_v = fvd.name; init_min = 0;
                    } else if (fvd.init is IntLiteral && ((IntLiteral) fvd.init).value >= 0) {
                        init_v = fvd.name; init_min = ((IntLiteral) fvd.init).value;
                    }
                }
                if (init_v != null && !bce_stmt_only_inc (fs.step, init_v))
                    init_v = null;
                int bb_body = new_bb ();
                int bb_step = new_bb ();
                int bb_cond = new_bb ();
                int bb_end = new_bb ();
                if (fs.condition != null) {
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                    blocks[cur_bb].succs.add (bb_cond);
                } else {
                    if (cur_bb + 1 != bb_body)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_body });
                    blocks[cur_bb].succs.add (bb_body);
                }

                int old_w = loop_weight;
                if (loop_weight < 1000) loop_weight *= 10;

                break_bbs.add (bb_end);
                continue_bbs.add (bb_step);
                cur_bb = bb_body;
                bool pushed_f = bce_try_push_cond (fs.condition, fs.body, init_v, init_min);
                lower_stmt (fs.body);
                if (pushed_f) bce_pop_bnd ();
                if (!bb_ends_with_term (cur_bb)) {
                    if (cur_bb + 1 != bb_step)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_step });
                    blocks[cur_bb].succs.add (bb_step);
                }
                cur_bb = bb_step;
                if (fs.step != null)
                    lower_stmt (fs.step);
                if (!bb_ends_with_term (cur_bb)) {
                    if (cur_bb + 1 != bb_cond)
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                    blocks[cur_bb].succs.add (bb_cond);
                }
                cur_bb = bb_cond;
                if (fs.condition != null) {
                    lower_cond_jump_true (fs.condition, bb_body, bb_end);
                } else {
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_body });
                    blocks[cur_bb].succs.add (bb_body);
                }

                break_bbs.length = break_bbs.length - 1;
                continue_bbs.length = continue_bbs.length - 1;
                loop_weight = old_w;
                pop_vars_lower (mark);
                cur_bb = bb_end;
                return;
            }
            if (s is SwitchStatement) {
                var sw = (SwitchStatement) s;
                int tv = lower_expr (sw.target);
                int bb_end = new_bb ();
                int bb_default = sw.has_default ? new_bb () : bb_end;
                var case_bbs = new GenericArray<int> ();
                for (int ci = 0; ci < sw.cases.length; ci++)
                    case_bbs.add (new_bb ());
                for (int ci = 0; ci < sw.cases.length; ci++) {
                    var sc = sw.cases[ci];
                    for (int vi = 0; vi < sc.values.length; vi++) {
                        int cv = lower_expr (sc.values[vi]);
                        int cmp_v = new_vreg ();
                        emit_ir (new IRInst () { op = IROp.BIN, sop = "!=", dst = cmp_v, lhs = tv, rhs = cv });
                        int bb_next = new_bb ();
                        emit_ir (new IRInst () { op = IROp.TEST_JMP_FALSE, lhs = cmp_v, target_bb = case_bbs[ci] });
                        if (cur_bb + 1 != bb_next)
                            emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_next });
                        blocks[cur_bb].succs.add (case_bbs[ci]);
                        blocks[cur_bb].succs.add (bb_next);
                        cur_bb = bb_next;
                    }
                }
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_default });
                blocks[cur_bb].succs.add (bb_default);
                break_bbs.add (bb_end);
                for (int ci = 0; ci < sw.cases.length; ci++) {
                    cur_bb = case_bbs[ci];
                    int mark = var_names.length;
                    var sc = sw.cases[ci];
                    for (int bi = 0; bi < sc.body.length; bi++)
                        lower_stmt (sc.body[bi]);
                    var_names.length = mark;
                    var_vregs.length = mark;
                    var_types.length = mark;
                    var_tnames.length = mark;
                    if (!bb_ends_with_term (cur_bb)) {
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_end });
                        blocks[cur_bb].succs.add (bb_end);
                    }
                }
                if (sw.has_default) {
                    cur_bb = bb_default;
                    int mark = var_names.length;
                    for (int bi = 0; bi < sw.default_body.length; bi++)
                        lower_stmt (sw.default_body[bi]);
                    var_names.length = mark;
                    var_vregs.length = mark;
                    var_types.length = mark;
                    var_tnames.length = mark;
                    if (!bb_ends_with_term (cur_bb)) {
                        emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_end });
                        blocks[cur_bb].succs.add (bb_end);
                    }
                }
                break_bbs.length = break_bbs.length - 1;
                cur_bb = bb_end;
                return;
            }
            if (s is ForeachStatement) {
                var fe = (ForeachStatement) s;
                int ai = lookup_var (((VarRef) fe.collection).name);
                int arr_v = var_vregs[ai];
                int len_v = new_vreg ();
                emit_ir (new IRInst () { op = IROp.ARR_LEN, dst = len_v, lhs = arr_v });
                int idx_v = new_vreg ();
                if (fe.is_reverse)
                    emit_ir (new IRInst () { op = IROp.BIN_IMM, sop = "-", dst = idx_v, lhs = len_v, imm = 1 });
                else
                    emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = idx_v, imm = 0 });
                ValaType et = fe.elem_type;
                string etn = fe.elem_type_name;
                if (fe.infer_type) {
                    et = ValaType.INT;
                    string atn = var_tnames[ai];
                    if (atn.has_suffix ("[]")) etn = atn.substring (0, atn.length - 2);
                    else if (atn != "") etn = atn;
                    else etn = "int64";
                }
                int bb_cond = new_bb ();
                int bb_body = new_bb ();
                int bb_step = new_bb ();
                int bb_end = new_bb ();
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                blocks[cur_bb].succs.add (bb_cond);
                int old_w = loop_weight;
                if (loop_weight < 1000) loop_weight *= 10;
                break_bbs.add (bb_end);
                continue_bbs.add (bb_step);
                cur_bb = bb_cond;
                if (fe.is_reverse)
                    emit_ir (new IRInst () { op = IROp.CMP_IMM_JMP_FALSE, sop = ">=", lhs = idx_v, imm = 0, target_bb = bb_end });
                else
                    emit_ir (new IRInst () { op = IROp.CMP_JMP_FALSE, sop = "<", lhs = idx_v, rhs = len_v, target_bb = bb_end });
                blocks[cur_bb].succs.add (bb_body);
                blocks[cur_bb].succs.add (bb_end);
                cur_bb = bb_body;
                int mark = var_names.length;
                bool eu32 = (etn == "uint32" || etn == "uint");
                int elem_v = new_vreg (false, is_unsigned_name (etn), eu32);
                emit_ir (new IRInst () { op = IROp.ARR_LOAD, dst = elem_v, lhs = arr_v, rhs = idx_v, bounds_check = false });
                if (narrow_sop_for (etn) != "")
                    emit_narrow_or_mov (elem_v, elem_v, etn);
                var_names.add (fe.var_name);
                var_vregs.add (elem_v);
                var_types.add (et);
                var_tnames.add (etn);
                push_var_meta (fe.line, fe.column, true);
                lower_stmt (fe.body);
                pop_vars_lower (mark);
                if (!bb_ends_with_term (cur_bb)) {
                    emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_step });
                    blocks[cur_bb].succs.add (bb_step);
                }
                cur_bb = bb_step;
                emit_ir (new IRInst () { op = IROp.BIN_IMM, sop = fe.is_reverse ? "-" : "+", dst = idx_v, lhs = idx_v, imm = 1 });
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = bb_cond });
                blocks[cur_bb].succs.add (bb_cond);
                break_bbs.length = break_bbs.length - 1;
                continue_bbs.length = continue_bbs.length - 1;
                loop_weight = old_w;
                cur_bb = bb_end;
                return;
            }
            if (s is BreakStatement && break_bbs.length > 0) {
                int t = break_bbs[break_bbs.length - 1];
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = t });
                blocks[cur_bb].succs.add (t);
                cur_bb = new_bb ();
                return;
            }
            if (s is ContinueStatement && continue_bbs.length > 0) {
                int t = continue_bbs[continue_bbs.length - 1];
                emit_ir (new IRInst () { op = IROp.JMP, target_bb = t });
                blocks[cur_bb].succs.add (t);
                cur_bb = new_bb ();
                return;
            }
        }

        private bool bb_ends_with_term (int bb) {
            var insts = blocks[bb].insts;
            if (insts.length == 0) return false;
            var op = insts[insts.length - 1].op;
            return op == IROp.JMP || op == IROp.RET || op == IROp.RET_VOID
                || op == IROp.TRE_JUMP || op == IROp.TAIL_CALL;
        }

        private bool stmt_has_assoc_tre (Statement? s) {
            if (s == null) return false;
            if (s is BlockStatement) {
                var blk = (BlockStatement) s;
                for (int i = 0; i < blk.statements.length; i++) {
                    if (stmt_has_assoc_tre (blk.statements[i])) return true;
                }
                return false;
            }
            if (s is ReturnStatement) {
                var r = (ReturnStatement) s;
                if (r.value is BinaryExpr) {
                    var b = (BinaryExpr) r.value;
                    if (b.op == "+" && b.right is CallExpr && ((CallExpr) b.right).callee == cur_fn_name)
                        return true;
                }
                return false;
            }
            if (s is IfStatement) {
                var ifs = (IfStatement) s;
                return stmt_has_assoc_tre (ifs.then_body) || stmt_has_assoc_tre (ifs.else_body);
            }
            if (s is WhileStatement) return stmt_has_assoc_tre (((WhileStatement) s).body);
            if (s is ForStatement) return stmt_has_assoc_tre (((ForStatement) s).body);
            return false;
        }

        // ------------------------------------------------------------------
        // Liveness + Pereira-Palsberg Puzzle Solver
        // ------------------------------------------------------------------

        private int[] vreg_phys;     // -1 = spilled
        private int[] vreg_spill;    // >= 0 spill slot index
        private int num_spills = 0;
        private bool[] used_callee = new bool[5]; // RBX, R12..R15
        private bool has_calls = false;

        private static IRInst clone_ir_inst (IRInst src) {
            var c = new IRInst () {
                op = src.op, dst = src.dst, lhs = src.lhs, rhs = src.rhs,
                aux1 = src.aux1, aux2 = src.aux2, aux3 = src.aux3, aux4 = src.aux4,
                imm = src.imm, sop = src.sop, str_val = src.str_val,
                target_bb = src.target_bb, is_unsigned = src.is_unsigned,
                is_32bit = src.is_32bit, bounds_check = src.bounds_check
            };
            for (int i = 0; i < src.args.length; i++)
                c.args.add (src.args[i]);
            return c;
        }

        private void optimize_loop_fields () {
            int orig_nbb = blocks.length;
            for (int hdr = 0; hdr < orig_nbb; hdr++) {
                // Find single back-edge (tail >= hdr) and single preheader (pre < hdr)
                int back_tail = -1;
                int back_cnt = 0;
                int pre = -1;
                int pre_cnt = 0;
                for (int b = 0; b < blocks.length; b++) {
                    var succs = blocks[b].succs;
                    for (int si = 0; si < succs.length; si++) {
                        if (succs[si] == hdr) {
                            if (b >= hdr) { back_tail = b; back_cnt++; }
                            else { pre = b; pre_cnt++; }
                        }
                    }
                }
                if (back_cnt != 1 || pre_cnt != 1 || back_tail < hdr || pre < 0)
                    continue;
                if (blocks[pre].succs.length != 1 || blocks[pre].succs[0] != hdr)
                    continue;

                // Require hdr to be a single-block condition with 2 succs (body + exit)
                var h_insts = blocks[hdr].insts;
                var h_succs = blocks[hdr].succs;
                if (h_insts.length == 0 || h_succs.length != 2)
                    continue;
                int cmp_idx = h_insts.length - 1;
                if (h_insts[cmp_idx].op == IROp.JMP) {
                    if (cmp_idx < 1) continue;
                    cmp_idx--;
                }
                var cmp_op = h_insts[cmp_idx].op;
                if (cmp_op != IROp.CMP_JMP_FALSE && cmp_op != IROp.CMP_IMM_JMP_FALSE
                    && cmp_op != IROp.TEST_JMP_FALSE)
                    continue;
                int bb_end = h_insts[cmp_idx].target_bb;
                int bb_body = (h_succs[0] == bb_end) ? h_succs[1] : h_succs[0];
                if (bb_end < 0 || bb_body < 0 || bb_end == bb_body)
                    continue;

                // Collect natural loop blocks via backward BFS from back_tail to hdr
                var in_loop = new bool[blocks.length];
                var work = new GenericArray<int> ();
                in_loop[hdr] = true;
                if (!in_loop[back_tail]) {
                    in_loop[back_tail] = true;
                    work.add (back_tail);
                }
                bool irreducible = false;
                while (work.length > 0 && !irreducible) {
                    int cur = work[work.length - 1];
                    work.length = work.length - 1;
                    if (cur < hdr) { irreducible = true; break; }
                    for (int b = 0; b < blocks.length; b++) {
                        var bs = blocks[b].succs;
                        for (int si = 0; si < bs.length; si++) {
                            if (bs[si] == cur && !in_loop[b]) {
                                if (b < hdr) { irreducible = true; break; }
                                in_loop[b] = true;
                                work.add (b);
                            }
                        }
                    }
                }
                if (irreducible || in_loop[bb_end] || !in_loop[bb_body])
                    continue;

                // Ensure no FLD_LOAD/FLD_STORE/NULL_CHECK in hdr itself
                bool hdr_has_fld = false;
                for (int ii = 0; ii < h_insts.length; ii++) {
                    var op = h_insts[ii].op;
                    if (op == IROp.FLD_LOAD || op == IROp.FLD_STORE || op == IROp.NULL_CHECK) {
                        hdr_has_fld = true; break;
                    }
                }
                if (hdr_has_fld) continue;

                // Check loop safety: no calls/exits, single invariant obj_vreg
                int obj_vreg = -1;
                bool safe = true;
                bool need_null = false;
                var offs = new GenericArray<int> ();
                var written = new GenericArray<bool> ();
                var off_u = new GenericArray<bool> ();
                var off_u32 = new GenericArray<bool> ();
                for (int b = hdr; b < orig_nbb && safe; b++) {
                    if (!in_loop[b]) continue;
                    var insts = blocks[b].insts;
                    for (int ii = 0; ii < insts.length; ii++) {
                        var ins = insts[ii];
                        if (ins.op == IROp.CALL || ins.op == IROp.CALL_VTABLE
                            || ins.op == IROp.TAIL_CALL || ins.op == IROp.RET
                            || ins.op == IROp.RET_VOID || ins.op == IROp.TRE_JUMP
                            || ins.op == IROp.ARR_NEW || ins.op == IROp.CLS_NEW || ins.op == IROp.ARR_STACK
                            || ins.op == IROp.PRINT_STR || ins.op == IROp.PRINT_INT
                            || ins.op == IROp.BOUNDS_PANIC) {
                            safe = false; break;
                        }
                        if (ins.op == IROp.FLD_LOAD || ins.op == IROp.FLD_STORE
                            || ins.op == IROp.NULL_CHECK) {
                            int ov = (ins.op == IROp.FLD_STORE) ? ins.dst : ins.lhs;
                            if (obj_vreg < 0) obj_vreg = ov;
                            else if (obj_vreg != ov) { safe = false; break; }
                            if (ins.op == IROp.NULL_CHECK || ins.bounds_check)
                                need_null = true;
                            if (ins.op == IROp.FLD_LOAD || ins.op == IROp.FLD_STORE) {
                                int fi = -1;
                                for (int k = 0; k < offs.length; k++) {
                                    if (offs[k] == ins.imm) { fi = k; break; }
                                }
                                if (fi < 0) {
                                    if (offs.length >= 4) { safe = false; break; }
                                    offs.add ((int) ins.imm);
                                    written.add (ins.op == IROp.FLD_STORE);
                                    bool is_u = (ins.op == IROp.FLD_LOAD) ? ins.is_unsigned : vreg_is_unsigned[ins.lhs];
                                    bool is_u32 = (ins.op == IROp.FLD_LOAD) ? ins.is_32bit : vreg_is_u32[ins.lhs];
                                    off_u.add (is_u);
                                    off_u32.add (is_u32);
                                } else if (ins.op == IROp.FLD_STORE) {
                                    written[fi] = true;
                                }
                            }
                        }
                    }
                }
                if (!safe || obj_vreg < 0 || offs.length == 0)
                    continue;
                // Ensure obj_vreg is loop-invariant (never defined inside loop)
                for (int b = hdr; b < orig_nbb && safe; b++) {
                    if (!in_loop[b]) continue;
                    var insts = blocks[b].insts;
                    for (int ii = 0; ii < insts.length; ii++) {
                        var ins = insts[ii];
                        if (ins.dst == obj_vreg && ins.op != IROp.ARR_STORE
                            && ins.op != IROp.FLD_STORE) {
                            safe = false; break;
                        }
                    }
                }
                if (!safe) continue;

                // Allocate register vregs for each promoted field
                var reg_v = new GenericArray<int> ();
                for (int k = 0; k < offs.length; k++)
                    reg_v.add (new_vreg (false, off_u[k], off_u32[k]));

                // 1. Rotate entry: pre checks hdr condition -> bb_end (if false) or bb_pre_load (if true)
                int bb_pre_load = new_bb ();
                var pre_insts = blocks[pre].insts;
                if (pre_insts.length > 0 && pre_insts[pre_insts.length - 1].op == IROp.JMP)
                    pre_insts.length = pre_insts.length - 1;
                for (int ii = 0; ii <= cmp_idx; ii++)
                    pre_insts.add (clone_ir_inst (h_insts[ii]));
                pre_insts.add (new IRInst () { op = IROp.JMP, target_bb = bb_pre_load });
                blocks[pre].succs.length = 0;
                blocks[pre].succs.add (bb_end);
                blocks[pre].succs.add (bb_pre_load);

                // 2. bb_pre_load: null-check once, load fields once, jump to bb_body
                if (need_null)
                    blocks[bb_pre_load].insts.add (new IRInst () { op = IROp.NULL_CHECK, lhs = obj_vreg });
                for (int k = 0; k < offs.length; k++) {
                    blocks[bb_pre_load].insts.add (new IRInst () {
                        op = IROp.FLD_LOAD, dst = reg_v[k], lhs = obj_vreg,
                        imm = offs[k], is_unsigned = off_u[k], is_32bit = off_u32[k],
                        bounds_check = false
                    });
                }
                blocks[bb_pre_load].insts.add (new IRInst () { op = IROp.JMP, target_bb = bb_body });
                blocks[bb_pre_load].succs.add (bb_body);

                // 3. Rewrite loop body: remove NULL_CHECK, replace FLD_LOAD/FLD_STORE with register ops
                for (int b = hdr; b < orig_nbb; b++) {
                    if (!in_loop[b]) continue;
                    var old_insts = blocks[b].insts;
                    var new_insts = new GenericArray<IRInst> ();
                    for (int ii = 0; ii < old_insts.length; ii++) {
                        var ins = old_insts[ii];
                        if (ins.op == IROp.NULL_CHECK)
                            continue;
                        if (ins.op == IROp.FLD_LOAD) {
                            int fi = -1;
                            for (int k = 0; k < offs.length; k++) {
                                if (offs[k] == ins.imm) { fi = k; break; }
                            }
                            new_insts.add (new IRInst () {
                                op = IROp.MOV, dst = ins.dst, lhs = reg_v[fi]
                            });
                            continue;
                        }
                        if (ins.op == IROp.FLD_STORE) {
                            int fi = -1;
                            for (int k = 0; k < offs.length; k++) {
                                if (offs[k] == ins.imm) { fi = k; break; }
                            }
                            if (ins.sop == "=") {
                                new_insts.add (new IRInst () {
                                    op = IROp.MOV, dst = reg_v[fi], lhs = ins.lhs
                                });
                            } else {
                                string bop = (ins.sop == "+=") ? "+" : "-";
                                new_insts.add (new IRInst () {
                                    op = IROp.BIN, dst = reg_v[fi], sop = bop,
                                    lhs = reg_v[fi], rhs = ins.lhs,
                                    is_unsigned = off_u[fi], is_32bit = off_u32[fi]
                                });
                            }
                            continue;
                        }
                        new_insts.add (ins);
                    }
                    blocks[b].insts = new_insts;
                }

                // 4. Write back modified fields on every exit edge from loop
                bool any_written = false;
                for (int k = 0; k < written.length; k++) {
                    if (written[k]) { any_written = true; break; }
                }
                if (any_written) {
                    var exit_outs = new GenericArray<int> ();
                    var exit_wbs = new GenericArray<int> ();
                    for (int b = hdr; b < orig_nbb; b++) {
                        if (!in_loop[b]) continue;
                        var bs = blocks[b].succs;
                        for (int si = 0; si < bs.length; si++) {
                            int out_bb = bs[si];
                            if (out_bb < in_loop.length && in_loop[out_bb])
                                continue;
                            int wb_bb = -1;
                            for (int ei = 0; ei < exit_outs.length; ei++) {
                                if (exit_outs[ei] == out_bb) { wb_bb = exit_wbs[ei]; break; }
                            }
                            if (wb_bb < 0) {
                                wb_bb = new_bb ();
                                for (int k = 0; k < offs.length; k++) {
                                    if (!written[k]) continue;
                                    blocks[wb_bb].insts.add (new IRInst () {
                                        op = IROp.FLD_STORE, dst = obj_vreg, lhs = reg_v[k],
                                        imm = offs[k], sop = "=", bounds_check = false
                                    });
                                }
                                blocks[wb_bb].insts.add (new IRInst () {
                                    op = IROp.JMP, target_bb = out_bb
                                });
                                blocks[wb_bb].succs.add (out_bb);
                                exit_outs.add (out_bb);
                                exit_wbs.add (wb_bb);
                            }
                            bs[si] = wb_bb;
                            var binsts = blocks[b].insts;
                            for (int ii = 0; ii < binsts.length; ii++) {
                                if (binsts[ii].target_bb == out_bb)
                                    binsts[ii].target_bb = wb_bb;
                            }
                        }
                    }
                }
            }
        }

        private void promote_stack_arrays (int nparams) {
            int nv = next_vreg;
            if (nv <= 0) return;
            var def_count = new int[nv];
            var def_inst = new IRInst?[nv];
            for (int b = 0; b < blocks.length; b++) {
                var insts = blocks[b].insts;
                for (int ii = 0; ii < insts.length; ii++) {
                    var ins = insts[ii];
                    if (ins.dst >= 0 && ins.op != IROp.ARR_STORE) {
                        def_count[ins.dst]++;
                        def_inst[ins.dst] = ins;
                    }
                    if (ins.op == IROp.TRE_JUMP) {
                        for (int pi = 0; pi < cur_nparams; pi++)
                            def_count[pi]++;
                    }
                }
            }

            for (int b = 0; b < blocks.length; b++) {
                var insts = blocks[b].insts;
                for (int ii = 0; ii < insts.length; ii++) {
                    var ins = insts[ii];
                    if (ins.op != IROp.ARR_NEW) continue;
                    int d = ins.dst;
                    int lv = ins.lhs;
                    if (d < nparams || lv < nparams || def_count[d] != 1 || def_count[lv] != 1) continue;
                    var ldef = def_inst[lv];
                    if (ldef == null || ldef.op != IROp.MOV_IMM) continue;
                    int64 len = ldef.imm;
                    if (len < 0 || len > 64) continue;

                    // Determine target variable (either d directly or single MOV var_v = d)
                    int d_uses = 0;
                    int mov_target = -1;
                    for (int bb = 0; bb < blocks.length; bb++) {
                        var binsts = blocks[bb].insts;
                        for (int jj = 0; jj < binsts.length; jj++) {
                            var u = binsts[jj];
                            if (u.lhs == d) {
                                d_uses++;
                                if (u.op == IROp.MOV && u.dst >= nparams && def_count[u.dst] == 1)
                                    mov_target = u.dst;
                            }
                            if (u.rhs == d) d_uses++;
                            if (u.op == IROp.ARR_STORE && u.dst == d) d_uses++;
                            for (int ai = 0; ai < u.args.length; ai++) {
                                if (u.args[ai] == d) d_uses++;
                            }
                        }
                    }

                    int target_v = -1;
                    if (d_uses == 1 && mov_target >= 0) {
                        target_v = mov_target;
                    } else if (mov_target < 0) {
                        target_v = d;
                    } else {
                        continue;
                    }

                    // Ensure target_v never escapes (only used in ARR_LOAD, ARR_STORE dst, ARR_LEN)
                    bool safe = true;
                    for (int bb = 0; bb < blocks.length && safe; bb++) {
                        var binsts = blocks[bb].insts;
                        for (int jj = 0; jj < binsts.length; jj++) {
                            var u = binsts[jj];
                            if (u == ins) continue;
                            if (target_v != d && u.op == IROp.MOV && u.dst == target_v && u.lhs == d) continue;
                            if (u.op == IROp.ARR_LOAD) {
                                if (u.rhs == target_v || u.dst == target_v) { safe = false; break; }
                                continue;
                            }
                            if (u.op == IROp.ARR_STORE) {
                                if (u.lhs == target_v || u.rhs == target_v) { safe = false; break; }
                                continue;
                            }
                            if (u.op == IROp.ARR_LEN) {
                                if (u.dst == target_v) { safe = false; break; }
                                continue;
                            }
                            if (u.dst == target_v || u.lhs == target_v || u.rhs == target_v) {
                                safe = false;
                                break;
                            }
                            for (int ai = 0; ai < u.args.length; ai++) {
                                if (u.args[ai] == target_v) { safe = false; break; }
                            }
                        }
                    }
                    if (!safe) continue;

                    // A packed array has a different element layout; keep it on
                    // the heap instead of teaching this promotion about strides.
                    if (vreg_elem_kind[target_v] != ElemLayout.SLOT) continue;
                    int alloc_bytes = ((16 + (int) len * 8 + 15) & ~15);
                    if (stack_arr_bytes + alloc_bytes > 2048) continue;

                    for (int ai = arr_locals.length - 1; ai >= 0; ai--) {
                        if (arr_locals[ai] == target_v)
                            arr_locals.remove_index (ai);
                    }
                    stack_arr_bytes += alloc_bytes;
                    ins.op = IROp.ARR_STACK;
                    ins.lhs = -1;
                    ins.imm = len;
                    ins.target_bb = stack_arr_bytes;
                }
            }
        }

        private void solve_puzzles (int nparams) {
            int nv = next_vreg;
            vreg_phys = new int[nv];
            vreg_spill = new int[nv];
            for (int i = 0; i < nv; i++) {
                vreg_phys[i] = -1;
                vreg_spill[i] = -1;
            }

            // 1. Backward liveness analysis over blocks
            int nbb = blocks.length;
            int words = (nv + 63) / 64;
            if (words < 1) words = 1;
            var live_in = new uint64[nbb * words];
            var live_out = new uint64[nbb * words];
            var bb_use = new uint64[nbb * words];
            var bb_def = new uint64[nbb * words];

            for (int b = 0; b < nbb; b++) {
                var insts = blocks[b].insts;
                for (int ii = 0; ii < insts.length; ii++) {
                    var ins = insts[ii];
                    if (ins.lhs >= 0) add_use_bit (b * words, bb_use, bb_def, ins.lhs);
                    if (ins.rhs >= 0) add_use_bit (b * words, bb_use, bb_def, ins.rhs);
                    if (ins.aux1 >= 0) add_use_bit (b * words, bb_use, bb_def, ins.aux1);
                    if (ins.aux2 >= 0) add_use_bit (b * words, bb_use, bb_def, ins.aux2);
                    if (ins.aux3 >= 0) add_use_bit (b * words, bb_use, bb_def, ins.aux3);
                    if (ins.aux4 >= 0) add_use_bit (b * words, bb_use, bb_def, ins.aux4);
                    if ((ins.op == IROp.ARR_STORE || ins.op == IROp.FLD_STORE) && ins.dst >= 0)
                        add_use_bit (b * words, bb_use, bb_def, ins.dst);
                    for (int ai = 0; ai < ins.args.length; ai++)
                        add_use_bit (b * words, bb_use, bb_def, ins.args[ai]);
                    if (ins.dst >= 0 && ins.op != IROp.ARR_STORE && ins.op != IROp.FLD_STORE)
                        set_bit (bb_def, b * words, ins.dst);
                    if (ins.op == IROp.TRE_JUMP) {
                        for (int pi = 0; pi < cur_nparams; pi++)
                            set_bit (bb_def, b * words, pi);
                    }
                    if (has_heap_cleanup ()
                        && (ins.op == IROp.RET || ins.op == IROp.RET_VOID
                            || ins.op == IROp.TAIL_CALL)) {
                        for (int ai = 0; ai < arr_locals.length; ai++)
                            add_use_bit (b * words, bb_use, bb_def, arr_locals[ai]);
                        for (int ri = 0; ri < ref_locals.length; ri++)
                            add_use_bit (b * words, bb_use, bb_def, ref_locals[ri]);
                    }
                }
            }

            bool changed = true;
            while (changed) {
                changed = false;
                for (int b = nbb - 1; b >= 0; b--) {
                    for (int w = 0; w < words; w++) {
                        uint64 lo = 0;
                        for (int si = 0; si < blocks[b].succs.length; si++) {
                            int sbb = blocks[b].succs[si];
                            lo |= live_in[sbb * words + w];
                        }
                        if (lo != live_out[b * words + w]) {
                            live_out[b * words + w] = lo;
                            changed = true;
                        }
                        uint64 li = bb_use[b * words + w] | (lo & ~bb_def[b * words + w]);
                        if (li != live_in[b * words + w]) {
                            live_in[b * words + w] = li;
                            changed = true;
                        }
                    }
                }
            }

            // 2. Build interference + puzzle constraints per vreg
            var interf = new uint64[nv * words];
            var allowed_mask = new uint32[nv];
            var hint_phys = new int[nv];
            for (int i = 0; i < nv; i++) {
                allowed_mask[i] = (1u << NUM_PHYS) - 1u;
                hint_phys[i] = -1;
            }
            for (int i = 0; i < nparams && i < 6; i++) {
                if (!vreg_is_fp[i]) {
                    int gidx = 0;
                    for (int k = 0; k < i; k++) if (!vreg_is_fp[k]) gidx++;
                    hint_phys[i] = abi_arg_phys (gidx);
                }
            }

            var cur_live = new uint64[words];
            for (int b = 0; b < nbb; b++) {
                for (int w = 0; w < words; w++)
                    cur_live[w] = live_out[b * words + w];

                var insts = blocks[b].insts;
                for (int ii = insts.length - 1; ii >= 0; ii--) {
                    var ins = insts[ii];
                    bool is_call = (ins.op == IROp.CALL || ins.op == IROp.CALL_VTABLE
                                    || ins.op == IROp.ARR_NEW || ins.op == IROp.CLS_NEW
                                    || ins.op == IROp.PRINT_STR || ins.op == IROp.PRINT_INT);
                    if (is_call) has_calls = true;

                    int def = (ins.dst >= 0 && ins.op != IROp.ARR_STORE
                               && ins.op != IROp.FLD_STORE) ? ins.dst : -1;
                    if (def >= 0) {
                        for (int w = 0; w < words; w++) {
                            uint64 m = cur_live[w];
                            while (m != 0) {
                                int bit = ctz64 (m);
                                int u = w * 64 + bit;
                                if (u != def) {
                                    set_bit (interf, def * words, u);
                                    set_bit (interf, u * words, def);
                                }
                                m &= m - 1;
                            }
                        }
                        clear_bit (cur_live, 0, def);
                    }
                    if (ins.op == IROp.TRE_JUMP) {
                        for (int pi = 0; pi < cur_nparams; pi++) {
                            for (int w = 0; w < words; w++) {
                                uint64 m = cur_live[w];
                                while (m != 0) {
                                    int u = w * 64 + ctz64 (m);
                                    if (u != pi) {
                                        set_bit (interf, pi * words, u);
                                        set_bit (interf, u * words, pi);
                                    }
                                    m &= m - 1;
                                }
                            }
                            clear_bit (cur_live, 0, pi);
                        }
                        for (int ai = 0; ai < ins.args.length && ai < 6; ai++) {
                            if (hint_phys[ins.args[ai]] < 0)
                                hint_phys[ins.args[ai]] = abi_arg_phys (ai);
                        }
                    }

                    // The epilogue releases every array local after the last
                    // instruction, but those releases are not IR uses: without
                    // this, a vreg whose last real use is early (say the loop
                    // that walks the array) is free for reuse and its register
                    // holds garbage by the time the epilogue unrefs it.
                    if (has_heap_cleanup ()
                        && (ins.op == IROp.RET || ins.op == IROp.RET_VOID
                            || ins.op == IROp.TAIL_CALL)) {
                        for (int ai = 0; ai < arr_locals.length; ai++)
                            set_bit (cur_live, 0, arr_locals[ai]);
                        for (int ri = 0; ri < ref_locals.length; ri++)
                            set_bit (cur_live, 0, ref_locals[ri]);
                    }

                    // Apply x86-64 puzzle board constraints for live-across vregs:
                    if (is_call) {
                        // Live across CALL -> must fit in callee-saved pieces
                        uint32 gpr_callee_mask = ((1u << 5) - 1u) << FIRST_CALLEE;
                        uint32 xmm_callee_mask = emitter.target_windows ? (((1u << 10) - 1u) << 2) : 0u;
                        for (int w = 0; w < words; w++) {
                            uint64 m = cur_live[w];
                            while (m != 0) {
                                int u = w * 64 + ctz64 (m);
                                allowed_mask[u] &= vreg_is_fp[u] ? xmm_callee_mask : gpr_callee_mask;
                                m &= m - 1;
                            }
                        }
                        if (ins.op == IROp.CALL || ins.op == IROp.CALL_VTABLE) {
                            int gidx = 0;
                            for (int ai = 0; ai < ins.args.length && ai < 6; ai++) {
                                if (!vreg_is_fp[ins.args[ai]]) {
                                    if (hint_phys[ins.args[ai]] < 0)
                                        hint_phys[ins.args[ai]] = abi_arg_phys (gidx);
                                    gidx++;
                                }
                            }
                            if (def >= 0 && !vreg_is_fp[def] && hint_phys[def] < 0)
                                hint_phys[def] = 0; // RAX
                        }
                    } else if ((ins.op == IROp.BIN && (ins.sop == "/" || ins.sop == "%"))
                               || ins.op == IROp.MULHI) {
                        // Clobbers RAX (0) and RDX (2)
                        uint32 no_ax_dx = ~((1u << 0) | (1u << 2));
                        for (int w = 0; w < words; w++) {
                            uint64 m = cur_live[w];
                            while (m != 0) {
                                int u = w * 64 + ctz64 (m);
                                if (!vreg_is_fp[u]) allowed_mask[u] &= no_ax_dx;
                                m &= m - 1;
                            }
                        }
                    } else if (ins.op == IROp.GLB_LOAD || ins.op == IROp.GLB_STORE) {
                        // Clobbers RAX (0) for lea_rax_space
                        uint32 no_ax = ~(1u << 0);
                        if (ins.op == IROp.GLB_STORE && ins.lhs >= 0 && !vreg_is_fp[ins.lhs])
                            allowed_mask[ins.lhs] &= no_ax;
                        for (int w = 0; w < words; w++) {
                            uint64 m = cur_live[w];
                            while (m != 0) {
                                int u = w * 64 + ctz64 (m);
                                if (!vreg_is_fp[u]) allowed_mask[u] &= no_ax;
                                m &= m - 1;
                            }
                        }
                    } else if (ins.op == IROp.SIMD_ARR_COPY || ins.op == IROp.SIMD_ARR_FILL
                               || ins.op == IROp.SIMD_ARR_AXPY || ins.op == IROp.SIMD_ARR_BINOP) {
                        // SIMD_ARR_COPY clobbers RAX (0), RCX (1);
                        // SIMD_ARR_FILL / SIMD_ARR_AXPY / SIMD_ARR_BINOP clobber RAX (0), RCX (1), RDX (2).
                        uint32 clobber_mask = (ins.op == IROp.SIMD_ARR_COPY)
                            ? ~((1u << 0) | (1u << 1))
                            : ~((1u << 0) | (1u << 1) | (1u << 2));
                        if (ins.op == IROp.SIMD_ARR_AXPY || ins.op == IROp.SIMD_ARR_BINOP) {
                            if (ins.lhs >= 0 && !vreg_is_fp[ins.lhs]) allowed_mask[ins.lhs] &= clobber_mask;
                            if (ins.rhs >= 0 && !vreg_is_fp[ins.rhs]) allowed_mask[ins.rhs] &= clobber_mask;
                            if (ins.aux1 >= 0 && !vreg_is_fp[ins.aux1]) allowed_mask[ins.aux1] &= clobber_mask;
                            if (ins.aux2 >= 0 && !vreg_is_fp[ins.aux2]) allowed_mask[ins.aux2] &= clobber_mask;
                            if (ins.aux3 >= 0 && !vreg_is_fp[ins.aux3]) allowed_mask[ins.aux3] &= clobber_mask;
                            if (ins.aux4 >= 0 && !vreg_is_fp[ins.aux4]) allowed_mask[ins.aux4] &= clobber_mask;
                        }
                        for (int w = 0; w < words; w++) {
                            uint64 m = cur_live[w];
                            while (m != 0) {
                                int u = w * 64 + ctz64 (m);
                                if (!vreg_is_fp[u]) allowed_mask[u] &= clobber_mask;
                                m &= m - 1;
                            }
                        }
                    } else if (ins.op == IROp.SIMD_ARR_REDUCE) {
                        // SIMD_ARR_REDUCE uses RDX (2) as scratch for packed scalar tail
                        uint32 no_dx = ~(1u << 2);
                        if (ins.dst >= 0) allowed_mask[ins.dst] &= no_dx;
                        for (int w = 0; w < words; w++) {
                            uint64 m = cur_live[w];
                            while (m != 0) {
                                int u = w * 64 + ctz64 (m);
                                allowed_mask[u] &= no_dx;
                                m &= m - 1;
                            }
                        }
                    }

                    if (ins.op == IROp.RET && ins.lhs >= 0 && hint_phys[ins.lhs] < 0)
                        hint_phys[ins.lhs] = 0; // RAX

                    if (ins.lhs >= 0) set_bit (cur_live, 0, ins.lhs);
                    if (ins.rhs >= 0) set_bit (cur_live, 0, ins.rhs);
                    if (ins.aux1 >= 0) set_bit (cur_live, 0, ins.aux1);
                    if (ins.aux2 >= 0) set_bit (cur_live, 0, ins.aux2);
                    if (ins.aux3 >= 0) set_bit (cur_live, 0, ins.aux3);
                    if (ins.aux4 >= 0) set_bit (cur_live, 0, ins.aux4);
                    if ((ins.op == IROp.ARR_STORE || ins.op == IROp.FLD_STORE) && ins.dst >= 0) set_bit (cur_live, 0, ins.dst);
                    for (int ai = 0; ai < ins.args.length; ai++)
                        set_bit (cur_live, 0, ins.args[ai]);

                    if (ins.op == IROp.MOV && ins.dst >= 0 && ins.lhs >= 0) {
                        if (hint_phys[ins.dst] < 0 && hint_phys[ins.lhs] >= 0)
                            hint_phys[ins.dst] = hint_phys[ins.lhs];
                        else if (hint_phys[ins.lhs] < 0 && hint_phys[ins.dst] >= 0)
                            hint_phys[ins.lhs] = hint_phys[ins.dst];
                    }
                }
            }

            // Parameters are live at entry; ensure they interfere with each other
            for (int i = 0; i < nparams; i++) {
                for (int j = i + 1; j < nparams; j++) {
                    set_bit (interf, i * words, j);
                    set_bit (interf, j * words, i);
                }
            }

            // 3. Solve puzzle pieces ordered by (most constrained first, then highest weight)
            var order = new int[nv];
            for (int i = 0; i < nv; i++) order[i] = i;
            for (int i = 0; i < nv; i++) {
                int best = i;
                for (int j = i + 1; j < nv; j++) {
                    int a = order[j];
                    int b = order[best];
                    int pa = popcount32 (allowed_mask[a]);
                    int pb = popcount32 (allowed_mask[b]);
                    if (pa < pb || (pa == pb && vreg_weight[a] > vreg_weight[b]))
                        best = j;
                }
                int tmp = order[i];
                order[i] = order[best];
                order[best] = tmp;
            }

            for (int oi = 0; oi < nv; oi++) {
                int v = order[oi];
                uint32 avail = allowed_mask[v];
                for (int w = 0; w < words; w++) {
                    uint64 m = interf[v * words + w];
                    while (m != 0) {
                        int u = w * 64 + ctz64 (m);
                        if (vreg_phys[u] >= 0 && vreg_is_fp[u] == vreg_is_fp[v])
                            avail &= ~(1u << vreg_phys[u]);
                        m &= m - 1;
                    }
                }
                if (avail != 0) {
                    int chosen = -1;
                    int h = hint_phys[v];
                    if (h >= 0 && ((avail & (1u << h)) != 0)) {
                        chosen = h;
                    } else {
                        for (int p = 0; p < NUM_PHYS; p++) {
                            if ((avail & (1u << p)) != 0) {
                                chosen = p;
                                break;
                            }
                        }
                    }
                    vreg_phys[v] = chosen;
                    if (!vreg_is_fp[v]) {
                        if (chosen >= FIRST_CALLEE)
                            used_callee[chosen - FIRST_CALLEE] = true;
                    } else if (emitter.target_windows && chosen >= 2) {
                        used_callee_xmm[chosen - 2] = true;
                    }
                } else {
                    vreg_spill[v] = num_spills++;
                }
            }
        }

        private static void set_bit (uint64[] arr, int base_w, int bit) {
            arr[base_w + (bit >> 6)] |= (((uint64) 1) << (bit & 63));
        }

        private static void clear_bit (uint64[] arr, int base_w, int bit) {
            arr[base_w + (bit >> 6)] &= ~(((uint64) 1) << (bit & 63));
        }

        private static void add_use_bit (int base_w, uint64[] bb_use, uint64[] bb_def, int v) {
            int w = base_w + (v >> 6);
            uint64 mask = ((uint64) 1) << (v & 63);
            if ((bb_def[w] & mask) == 0)
                bb_use[w] |= mask;
        }

        private static int ctz64 (uint64 x) {
            int c = 0;
            while ((x & ((uint64) 1)) == 0) { x >>= 1; c++; }
            return c;
        }

        private static int popcount32 (uint32 x) {
            int c = 0;
            while (x != 0) { x &= x - 1; c++; }
            return c;
        }

        // ------------------------------------------------------------------
        // x86-64 Register-to-Register Code Emission
        // ------------------------------------------------------------------

        private Buffer code { get { return emitter.code; } }

        private void emit_rex (bool w, Reg r, Reg rm) {
            uint8 rex = (uint8) ((w ? 0x48 : 0x40)
                | (Reg.is_extended (r) ? 4 : 0)
                | (Reg.is_extended (rm) ? 1 : 0));
            if (rex != 0x40)
                code.u8 (rex);
        }

        private void emit_mov_rr (Reg dst, Reg src) {
            if (dst == src) return;
            emit_rex (true, src, dst);
            code.u8 (0x89);
            code.u8 ((uint8) (0xC0 | (((int) src & 7) << 3) | ((int) dst & 7)));
        }

        private void emit_mov_ri (Reg dst, int64 v) {
            int d7 = (int) dst & 7;
            if (v == 0) {
                emit_rex (false, dst, dst);
                code.u8 (0x31);
                code.u8 ((uint8) (0xC0 | (d7 << 3) | d7));
                return;
            }
            if (v > 0 && v <= int32.MAX) {
                if (Reg.is_extended (dst)) code.u8 (0x41);
                code.u8 ((uint8) (0xB8 + d7));
                code.u32le ((uint32) v);
                return;
            }
            if (v >= int32.MIN && v <= int32.MAX) {
                emit_rex (true, Reg.RAX, dst);
                code.u8 (0xC7);
                code.u8 ((uint8) (0xC0 | d7));
                code.u32le ((uint32) (int32) v);
                return;
            }
            emit_rex (true, Reg.RAX, dst);
            code.u8 ((uint8) (0xB8 + d7));
            code.u64le ((uint64) v);
        }

        private void emit_alu_rr (uint8 opcode, Reg dst, Reg src, bool is_64 = true) {
            emit_rex (is_64, src, dst);
            code.u8 (opcode);
            code.u8 ((uint8) (0xC0 | (((int) src & 7) << 3) | ((int) dst & 7)));
        }

        private void emit_alu_ri (uint8 subop, Reg dst, int32 imm, bool is_64 = true) {
            int d7 = (int) dst & 7;
            emit_rex (is_64, Reg.RAX, dst);
            if (imm >= -128 && imm <= 127) {
                code.u8 (0x83);
                code.u8 ((uint8) (0xC0 | (subop << 3) | d7));
                code.u8 ((uint8) imm);
            } else {
                code.u8 (0x81);
                code.u8 ((uint8) (0xC0 | (subop << 3) | d7));
                code.u32le ((uint32) imm);
            }
        }

        private void emit_imul_rr (Reg dst, Reg src, bool is_64 = true) {
            emit_rex (is_64, dst, src);
            code.u8 (0x0F); code.u8 (0xAF);
            code.u8 ((uint8) (0xC0 | (((int) dst & 7) << 3) | ((int) src & 7)));
        }

        private void emit_imul_rri (Reg dst, Reg src, int32 imm, bool is_64 = true) {
            emit_rex (is_64, dst, src);
            if (imm >= -128 && imm <= 127) {
                code.u8 (0x6B);
                code.u8 ((uint8) (0xC0 | (((int) dst & 7) << 3) | ((int) src & 7)));
                code.u8 ((uint8) imm);
            } else {
                code.u8 (0x69);
                code.u8 ((uint8) (0xC0 | (((int) dst & 7) << 3) | ((int) src & 7)));
                code.u32le ((uint32) imm);
            }
        }

        private void emit_shift_ri (uint8 subop, Reg dst, uint8 cnt, bool is_64 = true) {
            if (cnt == 0) return;
            emit_rex (is_64, Reg.RAX, dst);
            int d7 = (int) dst & 7;
            if (cnt == 1) {
                code.u8 (0xD1);
                code.u8 ((uint8) (0xC0 | (subop << 3) | d7));
            } else {
                code.u8 (0xC1);
                code.u8 ((uint8) (0xC0 | (subop << 3) | d7));
                code.u8 (cnt & (is_64 ? 63 : 31));
            }
        }

        private void emit_lea_disp (Reg dst, Reg base_r, int32 disp) {
            emit_rex (true, dst, base_r);
            code.u8 (0x8D);
            int d7 = (int) dst & 7;
            int b7 = (int) base_r & 7;
            if (disp >= -128 && disp <= 127) {
                code.u8 ((uint8) (0x40 | (d7 << 3) | b7));
                if (b7 == 4) code.u8 (0x24);
                code.u8 ((uint8) disp);
            } else {
                code.u8 ((uint8) (0x80 | (d7 << 3) | b7));
                if (b7 == 4) code.u8 (0x24);
                code.u32le ((uint32) disp);
            }
        }

        // lea dst, [base + index*2^scale_log2]   (displacement 0)
        // Returns false (emitting nothing) when the index has no SIB encoding,
        // i.e. rsp/r12: the SIB index field 100 means "no index".
        private bool emit_lea_index (Reg dst, Reg base_r, Reg index_r, int scale_log2) {
            if (((int) index_r & 7) == 4)
                return false;
            uint8 rex = (uint8) (0x48
                | (Reg.is_extended (dst) ? 4 : 0)
                | (Reg.is_extended (index_r) ? 2 : 0)
                | (Reg.is_extended (base_r) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x8D);
            int d7 = (int) dst & 7;
            int b7 = (int) base_r & 7;
            int i7 = (int) index_r & 7;
            // [rbp]/[r13] cannot be encoded with mod=00.
            int mod = (b7 == 5) ? 1 : 0;
            code.u8 ((uint8) ((mod << 6) | (d7 << 3) | 4));
            code.u8 ((uint8) ((scale_log2 << 6) | (i7 << 3) | b7));
            if (mod == 1) code.u8 (0x00);
            return true;
        }

        private void emit_load_rbp (Reg dst, int disp) {
            emit_rex (true, dst, Reg.RBP);
            code.u8 (0x8B);
            int d7 = (int) dst & 7;
            if (disp >= -128 && disp <= 127) {
                code.u8 ((uint8) (0x45 | (d7 << 3)));
                code.u8 ((uint8) disp);
            } else {
                code.u8 ((uint8) (0x85 | (d7 << 3)));
                code.u32le ((uint32) disp);
            }
        }

        private void emit_store_rbp (int disp, Reg src) {
            emit_rex (true, src, Reg.RBP);
            code.u8 (0x89);
            int s7 = (int) src & 7;
            if (disp >= -128 && disp <= 127) {
                code.u8 ((uint8) (0x45 | (s7 << 3)));
                code.u8 ((uint8) disp);
            } else {
                code.u8 ((uint8) (0x85 | (s7 << 3)));
                code.u32le ((uint32) disp);
            }
        }

        private void emit_load_sib8 (Reg dst, Reg arr_r, Reg idx_r, int8 disp) {
            uint8 rex = (uint8) (0x48
                | (Reg.is_extended (dst) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x8B);
            code.u8 ((uint8) (0x44 | (((int) dst & 7) << 3)));
            code.u8 ((uint8) (0xC0 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        // movzx/movsx dst, byte [arr + idx + 16]        0F B6/BE + SIB (scale 1)
        private void emit_load_sib_byte (Reg dst, Reg arr_r, Reg idx_r, int8 disp, bool signed_b) {
            uint8 rex = (uint8) (0x48
                | (Reg.is_extended (dst) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x0F);
            code.u8 (signed_b ? 0xBE : 0xB6);
            code.u8 ((uint8) (0x44 | (((int) dst & 7) << 3)));
            code.u8 ((uint8) (0x00 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        // movzx/movsx dst, word [arr + idx*2 + 16]      0F B7/BF + SIB (scale 2)
        private void emit_load_sib_word (Reg dst, Reg arr_r, Reg idx_r, int8 disp, bool signed_b) {
            uint8 rex = (uint8) (0x48
                | (Reg.is_extended (dst) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x0F);
            code.u8 (signed_b ? 0xBF : 0xB7);
            code.u8 ((uint8) (0x44 | (((int) dst & 7) << 3)));
            code.u8 ((uint8) (0x40 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        // movsxd/mov dst, dword [arr + idx*4 + 16]      63 / 8B + SIB (scale 4)
        private void emit_load_sib_dword (Reg dst, Reg arr_r, Reg idx_r, int8 disp, bool signed_d) {
            uint8 rex = (uint8) ((Reg.is_extended (dst) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            if (signed_d)
                code.u8 ((uint8) (0x48 | rex));
            else if (rex != 0)
                code.u8 ((uint8) (0x40 | rex));
            code.u8 (signed_d ? 0x63 : 0x8B);
            code.u8 ((uint8) (0x44 | (((int) dst & 7) << 3)));
            code.u8 ((uint8) (0x80 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        private void emit_store_sib_byte (Reg arr_r, Reg idx_r, int8 disp, Reg src) {
            uint8 rex = (uint8) ((Reg.is_extended (src) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            if (rex != 0 || ((int) src >= 4 && (int) src < 8)) code.u8 ((uint8) (rex | 0x40));
            code.u8 (0x88);
            code.u8 ((uint8) (0x44 | (((int) src & 7) << 3)));
            code.u8 ((uint8) (0x00 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        private void emit_store_sib_word (Reg arr_r, Reg idx_r, int8 disp, Reg src) {
            code.u8 (0x66);
            uint8 rex = (uint8) ((Reg.is_extended (src) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            if (rex != 0) code.u8 ((uint8) (rex | 0x40));
            code.u8 (0x89);
            code.u8 ((uint8) (0x44 | (((int) src & 7) << 3)));
            code.u8 ((uint8) (0x40 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        private void emit_store_sib_dword (Reg arr_r, Reg idx_r, int8 disp, Reg src) {
            uint8 rex = (uint8) ((Reg.is_extended (src) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            if (rex != 0) code.u8 ((uint8) (rex | 0x40));
            code.u8 (0x89);
            code.u8 ((uint8) (0x44 | (((int) src & 7) << 3)));
            code.u8 ((uint8) (0x80 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        private void emit_store_sib8 (Reg arr_r, Reg idx_r, int8 disp, Reg src) {
            uint8 rex = (uint8) (0x48
                | (Reg.is_extended (src) ? 4 : 0)
                | (Reg.is_extended (idx_r) ? 2 : 0)
                | (Reg.is_extended (arr_r) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x89);
            code.u8 ((uint8) (0x44 | (((int) src & 7) << 3)));
            code.u8 ((uint8) (0xC0 | (((int) idx_r & 7) << 3) | ((int) arr_r & 7)));
            code.u8 ((uint8) disp);
        }

        private void emit_cmp_arr_len (Reg idx_r, Reg arr_r) {
            emit_rex (true, idx_r, arr_r);
            code.u8 (0x3B);
            int i7 = (int) idx_r & 7;
            int a7 = (int) arr_r & 7;
            code.u8 ((uint8) (0x40 | (i7 << 3) | a7));
            if (a7 == 4) code.u8 (0x24);
            code.u8 (8);
        }

        private void emit_load_disp8 (Reg dst, Reg base_r, int8 disp) {
            emit_rex (true, dst, base_r);
            code.u8 (0x8B);
            int b7 = (int) base_r & 7;
            code.u8 ((uint8) (0x40 | (((int) dst & 7) << 3) | b7));
            if (b7 == 4) code.u8 (0x24);
            code.u8 ((uint8) disp);
        }

        private void emit_load_disp (Reg dst, Reg base_r, int32 disp) {
            if (disp >= -128 && disp <= 127) {
                emit_load_disp8 (dst, base_r, (int8) disp);
                return;
            }
            emit_rex (true, dst, base_r);
            code.u8 (0x8B);
            int b7 = (int) base_r & 7;
            code.u8 ((uint8) (0x80 | (((int) dst & 7) << 3) | b7));
            if (b7 == 4) code.u8 (0x24);
            code.u32le ((uint32) disp);
        }

        private void emit_store_disp (Reg base_r, int32 disp, Reg src) {
            emit_rex (true, src, base_r);
            code.u8 (0x89);
            int b7 = (int) base_r & 7;
            if (disp >= -128 && disp <= 127) {
                code.u8 ((uint8) (0x40 | (((int) src & 7) << 3) | b7));
                if (b7 == 4) code.u8 (0x24);
                code.u8 ((uint8) (int8) disp);
            } else {
                code.u8 ((uint8) (0x80 | (((int) src & 7) << 3) | b7));
                if (b7 == 4) code.u8 (0x24);
                code.u32le ((uint32) disp);
            }
        }

        private void emit_heap_cleanup_unrefs () {
            for (int ai = 0; ai < arr_locals.length; ai++) {
                Reg av = read_vreg (arr_locals[ai], Reg.RDI);
                emit_mov_rr (Reg.RDI, av);
                emitter.call_rel32 ("__planc_unref");
            }
            for (int ri = 0; ri < ref_locals.length; ri++) {
                Reg rv = read_vreg (ref_locals[ri], Reg.RDI);
                emit_mov_rr (Reg.RDI, rv);
                emitter.call_rel32 ("__planc_unref");
            }
        }

        private void emit_test_rr (Reg a, Reg b) {
            emit_rex (true, a, b);
            code.u8 (0x85);
            code.u8 ((uint8) (0xC0 | (((int) a & 7) << 3) | ((int) b & 7)));
        }

        private void emit_setcc (Reg dst, uint8 cc) {
            int d = (int) dst;
            if (d >= 8)
                code.u8 (0x41);
            else if (d >= 4)
                code.u8 (0x40);
            code.u8 (0x0F); code.u8 (cc); code.u8 ((uint8) (0xC0 | (d & 7))); // setcc dst8
            if (d >= 8)
                code.u8 (0x45);
            else if (d >= 4)
                code.u8 (0x40);
            code.u8 (0x0F); code.u8 (0xB6); code.u8 ((uint8) (0xC0 | ((d & 7) << 3) | (d & 7))); // movzx dst32, dst8
        }

        // Condition-code dispatch on the operator's first character: comparing
        // Vala strings compiles to g_strcmp0, and these helpers run once per
        // comparison in the hottest emission loop.
        private static uint8 cmp_cc (string op, bool is_u) {
            char c0 = op[0];
            if (c0 == '=') return 0x94;
            if (c0 == '!') return 0x95;
            if (op.length == 1) {
                if (c0 == '<') return is_u ? 0x92 : 0x9C;
                return is_u ? 0x97 : 0x9F;
            }
            if (c0 == '<') return is_u ? 0x96 : 0x9E;
            return is_u ? 0x93 : 0x9D;
        }

        private static BranchKind inverted_br (string op, bool is_u) {
            char c0 = op[0];
            if (c0 == '=') return BranchKind.JNE;
            if (c0 == '!') return BranchKind.JE;
            if (op.length == 1) {
                if (c0 == '<') return is_u ? BranchKind.JAE : BranchKind.JGE;
                return is_u ? BranchKind.JBE : BranchKind.JLE;
            }
            if (c0 == '<') return is_u ? BranchKind.JA : BranchKind.JG;
            return is_u ? BranchKind.JB : BranchKind.JL;
        }

        private int spill_disp (int spill_idx) {
            return -8 * (spill_idx + 1);
        }

        private Reg read_vreg (int v, Reg scratch) {
            if (vreg_phys[v] >= 0)
                return phys_to_reg (vreg_phys[v]);
            emit_load_rbp (scratch, spill_disp (vreg_spill[v]));
            return scratch;
        }

        private Reg dst_reg_for (int v, Reg scratch) {
            if (vreg_phys[v] >= 0)
                return phys_to_reg (vreg_phys[v]);
            return scratch;
        }

        private void write_vreg_from (int v, Reg src) {
            if (vreg_phys[v] >= 0) {
                emit_mov_rr (phys_to_reg (vreg_phys[v]), src);
            } else {
                emit_store_rbp (spill_disp (vreg_spill[v]), src);
            }
        }

        private static int phys_to_xmm (int phys) {
            return 4 + phys;
        }

        private void emit_xmm_rex (uint8 prefix, bool w, int reg_x, int rm_x) {
            if (prefix != 0) code.u8 (prefix);
            uint8 rex = (uint8) (0x40 | (w ? 8 : 0) | ((reg_x >= 8) ? 4 : 0) | ((rm_x >= 8) ? 1 : 0));
            if (rex != 0x40) code.u8 (rex);
        }

        private void emit_movq_xmm_gpr (int x, Reg gpr) {
            code.u8 (0x66);
            uint8 rex = (uint8) (0x48 | ((x >= 8) ? 4 : 0) | (Reg.is_extended (gpr) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x0F); code.u8 (0x6E);
            code.u8 ((uint8) (0xC0 | ((x & 7) << 3) | ((int) gpr & 7)));
        }

        private void emit_movq_gpr_xmm (Reg gpr, int x) {
            code.u8 (0x66);
            uint8 rex = (uint8) (0x48 | ((x >= 8) ? 4 : 0) | (Reg.is_extended (gpr) ? 1 : 0));
            code.u8 (rex);
            code.u8 (0x0F); code.u8 (0x7E);
            code.u8 ((uint8) (0xC0 | ((x & 7) << 3) | ((int) gpr & 7)));
        }

        private void emit_movapd_xx (int dst_x, int src_x) {
            if (dst_x == src_x) return;
            emit_xmm_rex (0x66, false, dst_x, src_x);
            code.u8 (0x0F); code.u8 (0x28);
            code.u8 ((uint8) (0xC0 | ((dst_x & 7) << 3) | (src_x & 7)));
        }

        private void emit_xmm_rbp_disp (uint8 prefix, uint8 opc, int x, int32 disp) {
            emit_xmm_rex (prefix, false, x, 5);
            code.u8 (0x0F); code.u8 (opc);
            if (disp >= -128 && disp <= 127) {
                code.u8 ((uint8) (0x45 | ((x & 7) << 3)));
                code.u8 ((uint8) disp);
            } else {
                code.u8 ((uint8) (0x85 | ((x & 7) << 3)));
                code.u32le ((uint32) disp);
            }
        }

        private void emit_movsd_x_rbp (int x, int32 disp) { emit_xmm_rbp_disp (0xF2, 0x10, x, disp); }
        private void emit_movsd_rbp_x (int32 disp, int x) { emit_xmm_rbp_disp (0xF2, 0x11, x, disp); }
        private void emit_movups_x_rbp (int x, int32 disp) { emit_xmm_rbp_disp (0, 0x10, x, disp); }
        private void emit_movups_rbp_x (int32 disp, int x) { emit_xmm_rbp_disp (0, 0x11, x, disp); }

        private int read_fp_vreg (int v, int scratch_x) {
            if (vreg_phys[v] >= 0) return phys_to_xmm (vreg_phys[v]);
            emit_movsd_x_rbp (scratch_x, spill_disp (vreg_spill[v]));
            return scratch_x;
        }

        private int dst_xmm_for (int v, int scratch_x) {
            return (vreg_phys[v] >= 0) ? phys_to_xmm (vreg_phys[v]) : scratch_x;
        }

        private void write_fp_vreg_from (int v, int src_x) {
            if (vreg_phys[v] >= 0) {
                emit_movapd_xx (phys_to_xmm (vreg_phys[v]), src_x);
            } else {
                emit_movsd_rbp_x (spill_disp (vreg_spill[v]), src_x);
            }
        }

        private void emit_fp_bin_xx (string op, bool is_f32, int dst_x, int src_x) {
            uint8 opc = 0x58;
            if (op == "-") opc = 0x5C;
            else if (op == "*") opc = 0x59;
            else if (op == "/") opc = 0x5E;
            emit_xmm_rex (is_f32 ? (uint8) 0xF3 : (uint8) 0xF2, false, dst_x, src_x);
            code.u8 (0x0F); code.u8 (opc);
            code.u8 ((uint8) (0xC0 | ((dst_x & 7) << 3) | (src_x & 7)));
        }

        private void emit_vfmadd231_xxx (bool is_f32, int dst_x, int s1_x, int s2_x) {
            uint8 b1 = (uint8) ((dst_x < 8 ? 0x80 : 0) | 0x40 | (s2_x < 8 ? 0x20 : 0) | 0x02);
            uint8 b2 = (uint8) ((is_f32 ? 0x00 : 0x80) | ((~s1_x & 0x0F) << 3) | 0x01);
            code.u8 (0xC4); code.u8 (b1); code.u8 (b2);
            code.u8 (0xB8);
            code.u8 ((uint8) (0xC0 | ((dst_x & 7) << 3) | (s2_x & 7)));
        }

        private void emit_ucomis_xx (bool is_f32, int x1, int x2) {
            emit_xmm_rex (is_f32 ? (uint8) 0 : (uint8) 0x66, false, x1, x2);
            code.u8 (0x0F); code.u8 (0x2E);
            code.u8 ((uint8) (0xC0 | ((x1 & 7) << 3) | (x2 & 7)));
        }

        private void emit_fp_cmp_branch (string sop, bool is_f32, int lx, int rx, Label target_lbl, bool jump_if_false) {
            if (sop == "<" || sop == "<=") {
                emit_ucomis_xx (is_f32, rx, lx);
                if (jump_if_false)
                    emitter.branch ((sop == "<") ? BranchKind.JBE : BranchKind.JB, target_lbl);
                else
                    emitter.branch ((sop == "<") ? BranchKind.JA : BranchKind.JAE, target_lbl);
                return;
            }
            if (sop == ">" || sop == ">=") {
                emit_ucomis_xx (is_f32, lx, rx);
                if (jump_if_false)
                    emitter.branch ((sop == ">") ? BranchKind.JBE : BranchKind.JB, target_lbl);
                else
                    emitter.branch ((sop == ">") ? BranchKind.JA : BranchKind.JAE, target_lbl);
                return;
            }
            emit_ucomis_xx (is_f32, lx, rx);
            if (sop == "==") {
                if (jump_if_false) {
                    var fail_lbl = emitter.new_label ();
                    var ok_lbl = emitter.new_label ();
                    emitter.branch (BranchKind.JP, fail_lbl);
                    emitter.branch (BranchKind.JE, ok_lbl);
                    emitter.bind (fail_lbl);
                    emitter.branch (BranchKind.JMP, target_lbl);
                    emitter.bind (ok_lbl);
                } else {
                    var skip_lbl = emitter.new_label ();
                    emitter.branch (BranchKind.JP, skip_lbl);
                    emitter.branch (BranchKind.JE, target_lbl);
                    emitter.bind (skip_lbl);
                }
            } else {
                // "!="
                if (jump_if_false) {
                    var ne_lbl = emitter.new_label ();
                    emitter.branch (BranchKind.JP, ne_lbl);
                    emitter.branch (BranchKind.JE, target_lbl);
                    emitter.bind (ne_lbl);
                } else {
                    emitter.branch (BranchKind.JP, target_lbl);
                    emitter.branch (BranchKind.JNE, target_lbl);
                }
            }
        }

        private void emit_parallel_arg_moves (GenericArray<int> args) {
            int n = args.length;
            if (n == 0) return;
            var gpr_args = new GenericArray<int> ();
            var fp_args = new GenericArray<int> ();
            for (int i = 0; i < n; i++) {
                if (vreg_is_fp[args[i]]) fp_args.add (args[i]);
                else gpr_args.add (args[i]);
            }
            int ng = gpr_args.length;
            if (ng > 0) {
                var done = new bool[ng];
                for (int i = 0; i < ng; i++) {
                    int dst_p = abi_arg_phys (i);
                    int s = gpr_args[i];
                    if (vreg_phys[s] == dst_p) done[i] = true;
                }
                bool progress = true;
                while (progress) {
                    progress = false;
                    for (int i = 0; i < ng; i++) {
                        if (done[i]) continue;
                        int dst_p = abi_arg_phys (i);
                        bool blocked = false;
                        for (int j = 0; j < ng; j++) {
                            if (!done[j] && vreg_phys[gpr_args[j]] == dst_p) {
                                blocked = true;
                                break;
                            }
                        }
                        if (!blocked) {
                            Reg r = read_vreg (gpr_args[i], Reg.R10);
                            emit_mov_rr (phys_to_reg (dst_p), r);
                            done[i] = true;
                            progress = true;
                        }
                    }
                }
                // Break any remaining cycles using R10
                for (int i = 0; i < ng; i++) {
                    if (done[i]) continue;
                    int cur = i;
                    int start_dst_p = abi_arg_phys (i);
                    emit_mov_rr (Reg.R10, phys_to_reg (start_dst_p));
                    while (!done[cur]) {
                        int dst_p = abi_arg_phys (cur);
                        int src_p = vreg_phys[gpr_args[cur]];
                        if (src_p == start_dst_p) {
                            emit_mov_rr (phys_to_reg (dst_p), Reg.R10);
                            done[cur] = true;
                            break;
                        }
                        int next_idx = -1;
                        for (int j = 0; j < ng; j++) {
                            if (!done[j] && abi_arg_phys (j) == src_p) {
                                next_idx = j;
                                break;
                            }
                        }
                        emit_mov_rr (phys_to_reg (dst_p), phys_to_reg (src_p));
                        done[cur] = true;
                        if (next_idx < 0) break;
                        cur = next_idx;
                    }
                }
            }
            int nf = fp_args.length;
            if (nf > 0) {
                var fdone = new bool[nf];
                for (int i = 0; i < nf; i++) {
                    int s = fp_args[i];
                    if (vreg_phys[s] >= 0 && phys_to_xmm (vreg_phys[s]) == i) fdone[i] = true;
                }
                bool fprog = true;
                while (fprog) {
                    fprog = false;
                    for (int i = 0; i < nf; i++) {
                        if (fdone[i]) continue;
                        bool blocked = false;
                        for (int j = 0; j < nf; j++) {
                            int sj = fp_args[j];
                            if (!fdone[j] && vreg_phys[sj] >= 0 && phys_to_xmm (vreg_phys[sj]) == i) {
                                blocked = true;
                                break;
                            }
                        }
                        if (!blocked) {
                            int sx = read_fp_vreg (fp_args[i], 3);
                            emit_movapd_xx (i, sx);
                            fdone[i] = true;
                            fprog = true;
                        }
                    }
                }
                for (int i = 0; i < nf; i++) {
                    if (fdone[i]) continue;
                    int cur = i;
                    emit_movapd_xx (3, i);
                    while (!fdone[cur]) {
                        int src_x = phys_to_xmm (vreg_phys[fp_args[cur]]);
                        if (src_x == i) {
                            emit_movapd_xx (cur, 3);
                            fdone[cur] = true;
                            break;
                        }
                        int next_idx = -1;
                        for (int j = 0; j < nf; j++) {
                            if (!fdone[j] && j == src_x) { next_idx = j; break; }
                        }
                        emit_movapd_xx (cur, src_x);
                        fdone[cur] = true;
                        if (next_idx < 0) break;
                        cur = next_idx;
                    }
                }
            }
        }

        private void emit_machine_code (Function f, GenericArray<Symbol> symbols) {
            var start = emitter.here ();
            var callee_list = new GenericArray<Reg> ();
            Reg[] all_callee = { Reg.RBX, Reg.R12, Reg.R13, Reg.R14, Reg.R15 };
            for (int i = 0; i < 5; i++) {
                if (used_callee[i]) callee_list.add (all_callee[i]);
            }
            var callee_xmm_list = new GenericArray<int> ();
            if (emitter.target_windows) {
                for (int i = 0; i < 10; i++) {
                    if (used_callee_xmm[i]) callee_xmm_list.add (6 + i);
                }
            }

            int frame_bytes = (num_spills > 0) ? ((8 * num_spills + 15) & ~15) : 0;
            int xmm_save_bytes = 16 * callee_xmm_list.length;
            int total_frame_bytes = frame_bytes + xmm_save_bytes + stack_arr_bytes;
            // Ensure 16-byte stack alignment before CALLs:
            // push rbp (8) + callee_list (8 * k) + total_frame_bytes (mult of 16).
            // Since CALL pushed 8 bytes return addr, rbp is 16-aligned!
            // So total_frame_bytes + 8 * callee_list.length must be a multiple of 16 if has_calls!
            if (has_heap_cleanup ()) has_calls = true;
            bool need_pad = has_calls && ((callee_list.length % 2) == 1);
            int total_sub = total_frame_bytes + (need_pad ? 8 : 0);
            bool omit_frame = (total_sub == 0 && callee_list.length == 0
                               && !has_heap_cleanup () && !has_calls);

            // Shrink-wrapping fast path for early-return guard at function entry
            if (!omit_frame && f.body.length > 0
                && (f.return_type == ValaType.INT || f.return_type == ValaType.VOID)
                && !has_heap_cleanup ()
                && f.body[0] is IfStatement) {
                var ifs = (IfStatement) f.body[0];
                ReturnStatement? rs = null;
                if (ifs.else_body == null) {
                    if (ifs.then_body is ReturnStatement) {
                        rs = (ReturnStatement) ifs.then_body;
                    } else if (ifs.then_body is BlockStatement) {
                        var blk = (BlockStatement) ifs.then_body;
                        if (blk.statements.length == 1 && blk.statements[0] is ReturnStatement)
                            rs = (ReturnStatement) blk.statements[0];
                    }
                }
                if (rs != null && ifs.condition is BinaryExpr) {
                    var cb = (BinaryExpr) ifs.condition;
                    bool op_ok = (cb.op == "==" || cb.op == "!=" || cb.op == "<"
                                  || cb.op == "<=" || cb.op == ">" || cb.op == ">=");
                    int p_idx = -1;
                    int p_gpr_idx = -1;
                    int max_gpr_args = emitter.target_windows ? 4 : 6;
                    if (op_ok && cb.left is VarRef && cb.right is IntLiteral) {
                        string pname = ((VarRef) cb.left).name;
                        int gpr_i = 0;
                        for (int pi = 0; pi < f.params.length; pi++) {
                            var pt = f.params[pi].param_type;
                            bool is_fp_p = (pt == ValaType.DOUBLE || pt == ValaType.FLOAT);
                            int slot_i = emitter.target_windows ? pi : gpr_i;
                            if (f.params[pi].name == pname
                                && (pt == ValaType.INT || pt == ValaType.BOOL)
                                && slot_i < max_gpr_args) {
                                p_idx = pi;
                                p_gpr_idx = slot_i;
                                break;
                            }
                            if (!is_fp_p) gpr_i++;
                        }
                    }
                    int64 cmp_val = (p_idx >= 0) ? ((IntLiteral) cb.right).value : 0;
                    if (p_idx >= 0 && cmp_val >= -2147483648 && cmp_val <= 2147483647) {
                        bool ret_ok = false;
                        bool ret_is_void = (f.return_type == ValaType.VOID && rs.value == null);
                        bool ret_is_imm = false;
                        int64 ret_imm = 0;
                        int ret_gpr_idx = -1;
                        if (ret_is_void) {
                            ret_ok = true;
                        } else if (f.return_type == ValaType.INT && rs.value != null) {
                            if (rs.value is IntLiteral) {
                                ret_is_imm = true;
                                ret_imm = ((IntLiteral) rs.value).value;
                                ret_ok = true;
                            } else if (rs.value is VarRef) {
                                string rname = ((VarRef) rs.value).name;
                                int gpr_i = 0;
                                for (int pi = 0; pi < f.params.length; pi++) {
                                    var pt = f.params[pi].param_type;
                                    bool is_fp_p = (pt == ValaType.DOUBLE || pt == ValaType.FLOAT);
                                    int slot_i = emitter.target_windows ? pi : gpr_i;
                                    if (f.params[pi].name == rname
                                        && (pt == ValaType.INT || pt == ValaType.BOOL)
                                        && slot_i < max_gpr_args) {
                                        ret_gpr_idx = slot_i;
                                        ret_ok = true;
                                        break;
                                    }
                                    if (!is_fp_p) gpr_i++;
                                }
                            }
                        }
                        if (ret_ok) {
                            var slow_lbl = emitter.new_label ();
                            Reg lhs_r = phys_to_reg (abi_arg_phys (p_gpr_idx));
                            if (cmp_val == 0) emit_test_rr (lhs_r, lhs_r);
                            else emit_alu_ri (7, lhs_r, (int32) cmp_val);
                            bool is_u = is_unsigned_name (f.params[p_idx].type_name);
                            emitter.branch (inverted_br (cb.op, is_u), slow_lbl);
                            if (ret_is_void) {
                                emitter.xor_eax ();
                            } else if (ret_is_imm) {
                                emit_mov_ri (Reg.RAX, ret_imm);
                            } else {
                                emit_mov_rr (Reg.RAX, phys_to_reg (abi_arg_phys (ret_gpr_idx)));
                            }
                            emitter.xor_edx ();
                            emitter.ret ();
                            emitter.bind (slow_lbl);
                        }
                    }
                }
            }

            if (!omit_frame) {
                emitter.push_rbp ();
                emitter.mov_rsp_to_rbp ();
            }
            if (total_sub > 0)
                emitter.sub_rsp (total_sub);
            for (int i = 0; i < callee_xmm_list.length; i++)
                emit_movups_rbp_x (-(frame_bytes + 16 * (i + 1)), callee_xmm_list[i]);
            for (int i = 0; i < callee_list.length; i++)
                emitter.push_reg (callee_list[i]);

            // Move incoming parameters from ABI regs into their assigned locations (cycle-safe)
            int np = f.params.length;
            if (np > 0) {
                var p_abi_gpr = new int[np];
                var p_abi_xmm = new int[np];
                int gidx = 0;
                int xidx = 0;
                for (int i = 0; i < np; i++) {
                    if (vreg_is_fp[i]) {
                        p_abi_gpr[i] = -1;
                        p_abi_xmm[i] = xidx++;
                    } else {
                        p_abi_gpr[i] = abi_arg_phys (gidx++);
                        p_abi_xmm[i] = -1;
                    }
                }
                var p_done = new bool[np];
                for (int i = 0; i < np; i++) {
                    if (vreg_is_fp[i]) {
                        p_done[i] = true;
                        if (vreg_phys[i] < 0)
                            emit_movsd_rbp_x (spill_disp (vreg_spill[i]), p_abi_xmm[i]);
                    } else if (vreg_phys[i] < 0) {
                        emit_store_rbp (spill_disp (vreg_spill[i]), phys_to_reg (p_abi_gpr[i]));
                        p_done[i] = true;
                    } else if (vreg_phys[i] == p_abi_gpr[i]) {
                        p_done[i] = true;
                    }
                }
                bool prog = true;
                while (prog) {
                    prog = false;
                    for (int i = 0; i < np; i++) {
                        if (p_done[i]) continue;
                        int dp = vreg_phys[i];
                        bool blocked = false;
                        for (int j = 0; j < np; j++) {
                            if (!p_done[j] && p_abi_gpr[j] == dp) { blocked = true; break; }
                        }
                        if (!blocked) {
                            emit_mov_rr (phys_to_reg (dp), phys_to_reg (p_abi_gpr[i]));
                            p_done[i] = true;
                            prog = true;
                        }
                    }
                }
                for (int i = 0; i < np; i++) {
                    if (p_done[i]) continue;
                    int cur = i;
                    emit_mov_rr (Reg.R10, phys_to_reg (p_abi_gpr[cur]));
                    while (!p_done[cur]) {
                        int dp = vreg_phys[cur];
                        int nxt = -1;
                        for (int j = 0; j < np; j++) {
                            if (!p_done[j] && p_abi_gpr[j] == dp) { nxt = j; break; }
                        }
                        if (nxt < 0) {
                            emit_mov_rr (phys_to_reg (dp), Reg.R10);
                            p_done[cur] = true;
                        } else {
                            emit_mov_rr (phys_to_reg (dp), phys_to_reg (p_abi_gpr[nxt]));
                            p_done[cur] = true;
                            cur = nxt;
                        }
                    }
                }
                // Now move incoming FP params from XMM0..XMM5 into assigned XMM4..XMM15
                var fp_done = new bool[np];
                for (int i = 0; i < np; i++) {
                    if (!vreg_is_fp[i] || vreg_phys[i] < 0) { fp_done[i] = true; continue; }
                    if (phys_to_xmm (vreg_phys[i]) == p_abi_xmm[i]) fp_done[i] = true;
                }
                bool fprog = true;
                while (fprog) {
                    fprog = false;
                    for (int i = 0; i < np; i++) {
                        if (fp_done[i]) continue;
                        int dx = phys_to_xmm (vreg_phys[i]);
                        bool blocked = false;
                        for (int j = 0; j < np; j++) {
                            if (!fp_done[j] && p_abi_xmm[j] == dx) { blocked = true; break; }
                        }
                        if (!blocked) {
                            emit_movapd_xx (dx, p_abi_xmm[i]);
                            fp_done[i] = true;
                            fprog = true;
                        }
                    }
                }
                for (int i = 0; i < np; i++) {
                    if (fp_done[i]) continue;
                    int cur = i;
                    emit_movapd_xx (3, p_abi_xmm[cur]);
                    while (!fp_done[cur]) {
                        int dx = phys_to_xmm (vreg_phys[cur]);
                        int nxt = -1;
                        for (int j = 0; j < np; j++) {
                            if (!fp_done[j] && p_abi_xmm[j] == dx) { nxt = j; break; }
                        }
                        if (nxt < 0) {
                            emit_movapd_xx (dx, 3);
                            fp_done[cur] = true;
                        } else {
                            emit_movapd_xx (dx, p_abi_xmm[nxt]);
                            fp_done[cur] = true;
                            cur = nxt;
                        }
                    }
                }
            }

            for (int b = 0; b < blocks.length; b++)
                blocks[b].label = emitter.new_label ();

            int ret_count = 0;
            var tail_targets = new GenericArray<string> ();
            var tail_labels = new GenericArray<Label> ();
            for (int b = 0; b < blocks.length; b++) {
                var binsts = blocks[b].insts;
                for (int ii = 0; ii < binsts.length; ii++) {
                    var op = binsts[ii].op;
                    if (op == IROp.RET || op == IROp.RET_VOID) {
                        ret_count++;
                    } else if (op == IROp.TAIL_CALL) {
                        string tgt = binsts[ii].str_val;
                        bool found = false;
                        for (int ti = 0; ti < tail_targets.length; ti++) {
                            if (tail_targets[ti] == tgt) { found = true; break; }
                        }
                        if (!found) {
                            tail_targets.add (tgt);
                            tail_labels.add (emitter.new_label ());
                        }
                    }
                }
            }
            Label? epilogue_label = (ret_count > 1 && (callee_list.length >= 2 || total_sub > 0
                                                       || has_heap_cleanup ()))
                                    ? emitter.new_label () : null;

            var is_loop_header = new bool[blocks.length];
            for (int b = 0; b < blocks.length; b++) {
                var succs = blocks[b].succs;
                for (int si = 0; si < succs.length; si++) {
                    int tgt = succs[si];
                    if (tgt >= 0 && tgt <= b)
                        is_loop_header[tgt] = true;
                }
            }

            for (int b = 0; b < blocks.length; b++) {
                if (is_loop_header[b]) {
                    while ((code.length & 15) != 0)
                        code.u8 (0x90);
                }
                emitter.bind ((Label) blocks[b].label);
                var insts = blocks[b].insts;
                for (int ii = 0; ii < insts.length; ii++) {
                    var ins = insts[ii];
                    switch (ins.op) {
                        case IROp.MOV_IMM: {
                            Reg d = dst_reg_for (ins.dst, Reg.R10);
                            emit_mov_ri (d, ins.imm);
                            if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            break;
                        }
                        case IROp.MOV: {
                            if (vreg_is_fp[ins.dst]) {
                                int sx = read_fp_vreg (ins.lhs, 0);
                                write_fp_vreg_from (ins.dst, sx);
                            } else {
                                Reg s = read_vreg (ins.lhs, Reg.R10);
                                write_vreg_from (ins.dst, s);
                            }
                            break;
                        }
                        case IROp.FP_IMM: {
                            int dx = dst_xmm_for (ins.dst, 0);
                            if (ins.imm == 0) {
                                // pxor dx, dx
                                emit_xmm_rex (0x66, false, dx, dx);
                                code.u8 (0x0F); code.u8 (0xEF);
                                code.u8 ((uint8) (0xC0 | ((dx & 7) << 3) | (dx & 7)));
                            } else {
                                emit_mov_ri (Reg.RAX, ins.imm);
                                emit_movq_xmm_gpr (dx, Reg.RAX);
                            }
                            if (vreg_phys[ins.dst] < 0)
                                emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            break;
                        }
                        case IROp.FP_UNARY: {
                            int sx = read_fp_vreg (ins.lhs, 0);
                            int dx = dst_xmm_for (ins.dst, 0);
                            if (dx != sx) emit_movapd_xx (dx, sx);
                            emit_mov_ri (Reg.RAX, ins.is_32bit ? (int64) 0x80000000 : (int64) ((uint64) 1 << 63));
                            emit_movq_xmm_gpr (1, Reg.RAX);
                            emit_xmm_rex (0x66, false, dx, 1);
                            code.u8 (0x0F); code.u8 (0xEF);
                            code.u8 ((uint8) (0xC0 | ((dx & 7) << 3) | 1));
                            if (vreg_phys[ins.dst] < 0)
                                emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            break;
                        }
                        case IROp.FP_BIN: {
                            int lx = read_fp_vreg (ins.lhs, 0);
                            int rx = read_fp_vreg (ins.rhs, 1);
                            int dx = dst_xmm_for (ins.dst, 2);
                            if (dx == rx && dx != lx) {
                                emit_movapd_xx (1, rx);
                                rx = 1;
                            }
                            if (dx != lx) emit_movapd_xx (dx, lx);
                            emit_fp_bin_xx (ins.sop, ins.is_32bit, dx, rx);
                            if (vreg_phys[ins.dst] < 0)
                                emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            break;
                        }
                        case IROp.FP_FMA: {
                            int ax = read_fp_vreg (ins.lhs, 0);
                            int bx = read_fp_vreg (ins.rhs, 1);
                            int cx = read_fp_vreg (ins.aux1, 2);
                            int dx = dst_xmm_for (ins.dst, 3);
                            if (dx == ax || dx == bx) {
                                emit_movapd_xx (3, cx);
                                emit_vfmadd231_xxx (ins.is_32bit, 3, ax, bx);
                                write_fp_vreg_from (ins.dst, 3);
                            } else {
                                if (dx != cx) emit_movapd_xx (dx, cx);
                                emit_vfmadd231_xxx (ins.is_32bit, dx, ax, bx);
                                if (vreg_phys[ins.dst] < 0)
                                    emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            }
                            break;
                        }
                        case IROp.FP_CAST: {
                            if (ins.sop == "i2d" || ins.sop == "i2f") {
                                Reg sr = read_vreg (ins.lhs, Reg.RAX);
                                int dx = dst_xmm_for (ins.dst, 0);
                                emit_xmm_rex ((ins.sop == "i2d") ? (uint8) 0xF2 : (uint8) 0xF3, true, dx, (int) sr);
                                code.u8 (0x0F); code.u8 (0x2A);
                                code.u8 ((uint8) (0xC0 | ((dx & 7) << 3) | ((int) sr & 7)));
                                if (vreg_phys[ins.dst] < 0)
                                    emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            } else if (ins.sop == "d2i" || ins.sop == "f2i") {
                                int sx = read_fp_vreg (ins.lhs, 0);
                                Reg dr = dst_reg_for (ins.dst, Reg.RAX);
                                emit_xmm_rex ((ins.sop == "d2i") ? (uint8) 0xF2 : (uint8) 0xF3, true, (int) dr, sx);
                                code.u8 (0x0F); code.u8 (0x2C);
                                code.u8 ((uint8) (0xC0 | (((int) dr & 7) << 3) | (sx & 7)));
                                if (vreg_phys[ins.dst] < 0)
                                    emit_store_rbp (spill_disp (vreg_spill[ins.dst]), dr);
                            } else {
                                int sx = read_fp_vreg (ins.lhs, 0);
                                int dx = dst_xmm_for (ins.dst, 0);
                                emit_xmm_rex ((ins.sop == "f2d") ? (uint8) 0xF3 : (uint8) 0xF2, false, dx, sx);
                                code.u8 (0x0F); code.u8 (0x5A);
                                code.u8 ((uint8) (0xC0 | ((dx & 7) << 3) | (sx & 7)));
                                if (vreg_phys[ins.dst] < 0)
                                    emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            }
                            break;
                        }
                        case IROp.FP_CMP_SET: {
                            int lx = read_fp_vreg (ins.lhs, 0);
                            int rx = read_fp_vreg (ins.rhs, 1);
                            Reg d = dst_reg_for (ins.dst, Reg.RAX);
                            var l_true = emitter.new_label ();
                            var l_done = emitter.new_label ();
                            emit_fp_cmp_branch (ins.sop, ins.is_32bit, lx, rx, l_true, false);
                            emit_mov_ri (d, 0);
                            emitter.branch (BranchKind.JMP, l_done);
                            emitter.bind (l_true);
                            emit_mov_ri (d, 1);
                            emitter.bind (l_done);
                            if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            break;
                        }
                        case IROp.FP_CMP_JMP_FALSE: {
                            int lx = read_fp_vreg (ins.lhs, 0);
                            int rx = read_fp_vreg (ins.rhs, 1);
                            emit_fp_cmp_branch (ins.sop, ins.is_32bit, lx, rx, (Label) blocks[ins.target_bb].label, true);
                            break;
                        }
                        case IROp.UNARY: {
                            Reg s = read_vreg (ins.lhs, Reg.R10);
                            Reg d = dst_reg_for (ins.dst, Reg.R10);
                            if (ins.sop == "zext8") {
                                // movzx r64d, r8s
                                emit_rex (true, d, s);
                                code.u8 (0x0F); code.u8 (0xB6); code.u8 ((uint8) (0xC0 | (((int) d & 7) << 3) | ((int) s & 7)));
                            } else if (ins.sop == "sext8") {
                                // movsx r64d, r8s
                                emit_rex (true, d, s);
                                code.u8 (0x0F); code.u8 (0xBE); code.u8 ((uint8) (0xC0 | (((int) d & 7) << 3) | ((int) s & 7)));
                            } else if (ins.sop == "zext16") {
                                // movzx r64d, r16s
                                emit_rex (true, d, s);
                                code.u8 (0x0F); code.u8 (0xB7); code.u8 ((uint8) (0xC0 | (((int) d & 7) << 3) | ((int) s & 7)));
                            } else if (ins.sop == "sext16") {
                                // movsx r64d, r16s
                                emit_rex (true, d, s);
                                code.u8 (0x0F); code.u8 (0xBF); code.u8 ((uint8) (0xC0 | (((int) d & 7) << 3) | ((int) s & 7)));
                            } else if (ins.sop == "zext32") {
                                // mov r32d, r32s (zero-extends 32 -> 64 bits)
                                emit_rex (false, s, d);
                                code.u8 (0x89); code.u8 ((uint8) (0xC0 | (((int) s & 7) << 3) | ((int) d & 7)));
                            } else if (ins.sop == "sext32") {
                                // movsxd r64d, r32s
                                emit_rex (true, d, s);
                                code.u8 (0x63); code.u8 ((uint8) (0xC0 | (((int) d & 7) << 3) | ((int) s & 7)));
                            } else {
                                emit_mov_rr (d, s);
                                if (ins.sop == "-") {
                                    emit_rex (true, Reg.RAX, d);
                                    code.u8 (0xF7); code.u8 ((uint8) (0xD8 | ((int) d & 7)));
                                } else if (ins.sop == "~") {
                                    emit_rex (true, Reg.RAX, d);
                                    code.u8 (0xF7); code.u8 ((uint8) (0xD0 | ((int) d & 7)));
                                } else if (ins.sop == "!") {
                                    emit_test_rr (d, d);
                                    emit_setcc (d, 0x94);
                                }
                            }
                            if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            break;
                        }
                        case IROp.BIN_IMM: {
                            Reg s = read_vreg (ins.lhs, Reg.R10);
                            Reg d = dst_reg_for (ins.dst, Reg.R10);
                            int32 imm32 = (int32) ins.imm;
                            bool w64 = !ins.is_32bit;
                            if (ins.sop == "*") {
                                // x*(1+2^k) for k in 0..3 -> lea dst,[x+x*2^k]
                                // (x*2, x*3, x*5, x*9), one cycle, no flags.
                                int lg = pow2_exponent (ins.imm - 1);
                                bool lea_ok = false;
                                if (w64 && lg >= 0 && lg <= 3)
                                    lea_ok = emit_lea_index (d, s, s, lg);
                                if (!lea_ok)
                                    emit_imul_rri (d, s, imm32, w64);
                            } else if (ins.sop == "+") {
                                if (w64 && d != s) emit_lea_disp (d, s, imm32);
                                else { emit_mov_rr (d, s); emit_alu_ri (0, d, imm32, w64); }
                            } else if (ins.sop == "-") {
                                if (w64 && d != s) emit_lea_disp (d, s, -imm32);
                                else { emit_mov_rr (d, s); emit_alu_ri (5, d, imm32, w64); }
                            } else if (ins.sop == "&") {
                                emit_mov_rr (d, s); emit_alu_ri (4, d, imm32, w64);
                            } else if (ins.sop == "|") {
                                emit_mov_rr (d, s); emit_alu_ri (1, d, imm32, w64);
                            } else if (ins.sop == "^") {
                                emit_mov_rr (d, s); emit_alu_ri (6, d, imm32, w64);
                            } else if (ins.sop == "<<") {
                                emit_mov_rr (d, s); emit_shift_ri (4, d, (uint8) imm32, w64);
                            } else if (ins.sop == ">>") {
                                emit_mov_rr (d, s);
                                emit_shift_ri (ins.is_unsigned ? 5 : 7, d, (uint8) imm32, w64);
                            } else if (ins.sop == "rol32") {
                                emit_mov_rr (d, s);
                                emit_shift_ri (0, d, (uint8) imm32, false);
                            } else if (ins.sop == "rol64") {
                                emit_mov_rr (d, s);
                                emit_shift_ri (0, d, (uint8) imm32, true);
                            } else {
                                if (imm32 == 0) emit_test_rr (s, s);
                                else emit_alu_ri (7, s, imm32);
                                emit_setcc (d, cmp_cc (ins.sop, ins.is_unsigned));
                            }
                            if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            break;
                        }
                        case IROp.MULHI: {
                            // mulhi_u (lhs, rhs): mov rax, lhs; mul rhs; dst = rdx
                            // Both operands are read before rax is written, and a
                            // rhs that lives in rax is copied to a scratch that is
                            // neither operand, so any allocation works.
                            Reg l = read_vreg (ins.lhs, Reg.R10);
                            Reg r = (ins.rhs == ins.lhs) ? l : read_vreg (ins.rhs, Reg.R11);
                            if (r == Reg.RAX) {
                                Reg tmp = (l == Reg.R10) ? Reg.R11 : Reg.R10;
                                emit_mov_rr (tmp, Reg.RAX);
                                r = tmp;
                            }
                            emit_mov_rr (Reg.RAX, l);
                            emit_rex (true, Reg.RAX, r);
                            code.u8 (0xF7);
                            code.u8 ((uint8) (0xE0 | ((int) r & 7))); // mul r
                            write_vreg_from (ins.dst, Reg.RDX);
                            break;
                        }
                        case IROp.BIN: {
                            if (ins.sop == "/" || ins.sop == "%") {
                                Reg l = read_vreg (ins.lhs, Reg.R10);
                                Reg r = read_vreg (ins.rhs, Reg.R11);
                                emit_mov_rr (Reg.R11, r);
                                emit_mov_rr (Reg.RAX, l);
                                if (ins.is_unsigned) {
                                    emitter.xor_edx ();
                                    emit_rex (true, Reg.RAX, Reg.R11);
                                    code.u8 (0xF7); code.u8 (0xF3); // div r11
                                } else {
                                    emitter.cqo ();
                                    emit_rex (true, Reg.RAX, Reg.R11);
                                    code.u8 (0xF7); code.u8 (0xFB); // idiv r11
                                }
                                write_vreg_from (ins.dst, (ins.sop == "%") ? Reg.RDX : Reg.RAX);
                            } else if (ins.sop == "<<" || ins.sop == ">>") {
                                Reg l = read_vreg (ins.lhs, Reg.R10);
                                Reg r = read_vreg (ins.rhs, Reg.R11);
                                Reg d = dst_reg_for (ins.dst, Reg.R10);
                                // BMI2 VEX.LZ.<pp>.0F38.W<w> F7 /r: shlx (pp=1), sarx (pp=2), shrx (pp=3)
                                uint8 pp = (ins.sop == "<<") ? 1 : (ins.is_unsigned ? 3 : 2);
                                uint8 b1 = (uint8) (0x02 | (Reg.is_extended (d) ? 0 : 0x80) | 0x40 | (Reg.is_extended (l) ? 0 : 0x20));
                                uint8 b2 = (uint8) ((ins.is_32bit ? 0 : 0x80) | (((~((int) r)) & 0xF) << 3) | pp);
                                code.u8 (0xC4);
                                code.u8 (b1);
                                code.u8 (b2);
                                code.u8 (0xF7);
                                code.u8 ((uint8) (0xC0 | (((int) d & 7) << 3) | ((int) l & 7)));
                                if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            } else if (ins.sop == "+" || ins.sop == "-" || ins.sop == "*"
                                       || ins.sop == "&" || ins.sop == "|" || ins.sop == "^") {
                                Reg l = read_vreg (ins.lhs, Reg.R10);
                                Reg r = read_vreg (ins.rhs, Reg.R11);
                                Reg d = dst_reg_for (ins.dst, Reg.R10);
                                bool w64 = !ins.is_32bit;
                                if (w64 && ins.sop == "+" && d != l && d != r) {
                                    if (!emit_lea_index (d, l, r, 0)
                                        && !emit_lea_index (d, r, l, 0)) {
                                        emit_mov_rr (d, l);
                                        emit_alu_rr (0x01, d, r, w64);
                                    }
                                } else if (d == r && ins.sop != "-") {
                                    // Commutative: d == r, do d op= l!
                                    if (ins.sop == "+") emit_alu_rr (0x01, d, l, w64);
                                    else if (ins.sop == "*") emit_imul_rr (d, l, w64);
                                    else if (ins.sop == "&") emit_alu_rr (0x21, d, l, w64);
                                    else if (ins.sop == "|") emit_alu_rr (0x09, d, l, w64);
                                    else emit_alu_rr (0x31, d, l, w64);
                                } else {
                                    if (d == r) {
                                        emit_mov_rr (Reg.R11, r);
                                        r = Reg.R11;
                                    }
                                    emit_mov_rr (d, l);
                                    if (ins.sop == "+") emit_alu_rr (0x01, d, r, w64);
                                    else if (ins.sop == "-") emit_alu_rr (0x29, d, r, w64);
                                    else if (ins.sop == "*") emit_imul_rr (d, r, w64);
                                    else if (ins.sop == "&") emit_alu_rr (0x21, d, r, w64);
                                    else if (ins.sop == "|") emit_alu_rr (0x09, d, r, w64);
                                    else emit_alu_rr (0x31, d, r, w64);
                                }
                                if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            } else {
                                Reg l = read_vreg (ins.lhs, Reg.R10);
                                Reg r = read_vreg (ins.rhs, Reg.R11);
                                Reg d = dst_reg_for (ins.dst, Reg.R10);
                                emit_alu_rr (0x39, l, r);
                                emit_setcc (d, cmp_cc (ins.sop, ins.is_unsigned));
                                if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            }
                            break;
                        }
                        case IROp.CMP_IMM_JMP_FALSE: {
                            Reg l = read_vreg (ins.lhs, Reg.R10);
                            if (ins.imm == 0) emit_test_rr (l, l);
                            else emit_alu_ri (7, l, (int32) ins.imm);
                            emitter.branch (inverted_br (ins.sop, ins.is_unsigned), (Label) blocks[ins.target_bb].label);
                            break;
                        }
                        case IROp.CMP_JMP_FALSE: {
                            Reg l = read_vreg (ins.lhs, Reg.R10);
                            Reg r = read_vreg (ins.rhs, Reg.R11);
                            emit_alu_rr (0x39, l, r);
                            emitter.branch (inverted_br (ins.sop, ins.is_unsigned), (Label) blocks[ins.target_bb].label);
                            break;
                        }
                        case IROp.TEST_JMP_FALSE: {
                            Reg l = read_vreg (ins.lhs, Reg.R10);
                            emit_test_rr (l, l);
                            emitter.branch (BranchKind.JE, (Label) blocks[ins.target_bb].label);
                            break;
                        }
                        case IROp.JMP: {
                            if (ins.target_bb != b + 1)
                                emitter.branch (BranchKind.JMP, (Label) blocks[ins.target_bb].label);
                            break;
                        }
                        case IROp.BOUNDS_PANIC: {
                            used_bounds_panic = true;
                            emitter.branch (BranchKind.JMP, bounds_panic_label);
                            break;
                        }
                        case IROp.CALL: {
                            if (ins.bounds_check && ins.args.length > 0) {
                                Reg r0 = read_vreg (ins.args[0], Reg.RAX);
                                emit_test_rr (r0, r0);
                                used_null_panic = true;
                                emitter.branch (BranchKind.JE, null_panic_label);
                            }
                            emit_parallel_arg_moves (ins.args);
                            emitter.call_rel32 (ins.str_val);
                            if (ins.dst >= 0) {
                                if (vreg_is_fp[ins.dst])
                                    write_fp_vreg_from (ins.dst, 0);
                                else
                                    write_vreg_from (ins.dst, Reg.RAX);
                            }
                            break;
                        }
                        case IROp.CALL_VTABLE: {
                            if (ins.bounds_check && ins.args.length > 0) {
                                Reg r0 = read_vreg (ins.args[0], Reg.RAX);
                                emit_test_rr (r0, r0);
                                used_null_panic = true;
                                emitter.branch (BranchKind.JE, null_panic_label);
                            }
                            emit_parallel_arg_moves (ins.args);
                            emit_load_disp (Reg.RAX, Reg.RDI, 8);
                            emit_load_disp (Reg.RAX, Reg.RAX, (int32) (24 + 8 * ins.imm));
                            code.u8 (0xFF); code.u8 (0xD0); // call rax
                            if (ins.dst >= 0) {
                                if (vreg_is_fp[ins.dst])
                                    write_fp_vreg_from (ins.dst, 0);
                                else
                                    write_vreg_from (ins.dst, Reg.RAX);
                            }
                            break;
                        }
                        case IROp.VPTR_CMP_JMP_FALSE: {
                            Reg obj = read_vreg (ins.lhs, Reg.R10);
                            if (ins.bounds_check) {
                                emit_test_rr (obj, obj);
                                used_null_panic = true;
                                emitter.branch (BranchKind.JE, null_panic_label);
                            }
                            emit_load_disp (Reg.R11, obj, 8);
                            emitter.lea_rax_space ((int) ins.imm, PatchSpace.RODATA);
                            // cmp r11, rax
                            code.u8 (0x49); code.u8 (0x39); code.u8 (0xC3);
                            emitter.branch (BranchKind.JNE, (Label) blocks[ins.target_bb].label);
                            break;
                        }
                        case IROp.NULL_CHECK: {
                            Reg obj = read_vreg (ins.lhs, Reg.R10);
                            emit_test_rr (obj, obj);
                            used_null_panic = true;
                            emitter.branch (BranchKind.JE, null_panic_label);
                            break;
                        }
                        case IROp.FLD_LOAD: {
                            Reg obj = read_vreg (ins.lhs, Reg.R10);
                            if (ins.bounds_check) {
                                emit_test_rr (obj, obj);
                                used_null_panic = true;
                                emitter.branch (BranchKind.JE, null_panic_label);
                            }
                            if (vreg_is_fp[ins.dst]) {
                                emit_load_disp (Reg.RAX, obj, (int32) ins.imm);
                                int dx = dst_xmm_for (ins.dst, 0);
                                emit_movq_xmm_gpr (dx, Reg.RAX);
                                if (vreg_phys[ins.dst] < 0)
                                    emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            } else {
                                Reg dst = (vreg_phys[ins.dst] >= 0) ? (Reg) vreg_phys[ins.dst] : Reg.RAX;
                                emit_load_disp (dst, obj, (int32) ins.imm);
                                write_vreg_from (ins.dst, dst);
                            }
                            break;
                        }
                        case IROp.FLD_STORE: {
                            Reg obj = read_vreg (ins.dst, Reg.R10);
                            Reg val;
                            if (vreg_is_fp[ins.lhs]) {
                                int sx = read_fp_vreg (ins.lhs, 0);
                                emit_movq_gpr_xmm (Reg.R11, sx);
                                val = Reg.R11;
                            } else {
                                val = read_vreg (ins.lhs, Reg.R11);
                            }
                            if (obj == Reg.R11 && val == Reg.R10) {
                                code.u8 (0x49); code.u8 (0x87); code.u8 (0xD3); // xchg r10, r11
                                obj = Reg.R10; val = Reg.R11;
                            }
                            if (ins.bounds_check) {
                                emit_test_rr (obj, obj);
                                used_null_panic = true;
                                emitter.branch (BranchKind.JE, null_panic_label);
                            }
                            int32 disp = (int32) ins.imm;
                            if (ins.sop == "=") {
                                emit_store_disp (obj, disp, val);
                            } else {
                                emit_load_disp (Reg.RAX, obj, disp);
                                // add/sub rax, val
                                emit_rex (true, val, Reg.RAX);
                                code.u8 ((ins.sop == "+=") ? 0x01 : 0x29);
                                code.u8 ((uint8) (0xC0 | (((int) val & 7) << 3)));
                                emit_store_disp (obj, disp, Reg.RAX);
                            }
                            break;
                        }
                        case IROp.GLB_LOAD: {
                            int gi = (int) ins.imm;
                            emitter.lea_rax_space (global_offsets[gi], global_spaces[gi]);
                            // mov rax, [rax]
                            code.u8 (0x48); code.u8 (0x8B); code.u8 (0x00);
                            if (vreg_is_fp[ins.dst]) {
                                int dx = dst_xmm_for (ins.dst, 0);
                                emit_movq_xmm_gpr (dx, Reg.RAX);
                                if (vreg_phys[ins.dst] < 0)
                                    emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            } else {
                                write_vreg_from (ins.dst, Reg.RAX);
                            }
                            break;
                        }
                        case IROp.GLB_STORE: {
                            int gi = (int) ins.imm;
                            Reg sv;
                            if (vreg_is_fp[ins.lhs]) {
                                int sx = read_fp_vreg (ins.lhs, 0);
                                emit_movq_gpr_xmm (Reg.R10, sx);
                                sv = Reg.R10;
                            } else {
                                sv = read_vreg (ins.lhs, Reg.R10);
                                if (sv == Reg.RAX) {
                                    emit_mov_rr (Reg.R10, sv);
                                    sv = Reg.R10;
                                }
                            }
                            emitter.lea_rax_space (global_offsets[gi], global_spaces[gi]);
                            // mov [rax], sv
                            emit_rex (true, sv, Reg.RAX);
                            code.u8 (0x89); code.u8 ((uint8) (0x00 | (((int) sv & 7) << 3)));
                            break;
                        }
                        case IROp.CLS_NEW: {
                            emit_mov_ri (Reg.RDI, ins.imm);
                            emitter.mov_esi_imm (2);
                            emitter.call_rel32 ("__planc_alloc");
                            emitter.lea_rcx_space (ins.aux1, PatchSpace.RODATA);
                            emitter.store_rax_8_rcx ();
                            write_vreg_from (ins.dst, Reg.RAX);
                            break;
                        }
                        case IROp.ARR_NEW: {
                            Reg lv = read_vreg (ins.lhs, Reg.R10);
                            int new_stride = ElemLayout.stride (vreg_elem_kind[ins.dst]);
                            if (ins.bounds_check) {
                                int64 max_n = (int64.MAX - 16) / new_stride;
                                emit_mov_ri (Reg.R11, max_n);
                                emit_alu_rr (0x39, lv, Reg.R11); // cmp lv, max_n
                                used_bounds_panic = true;
                                emitter.branch (BranchKind.JA, bounds_panic_label);
                            }
                            emit_mov_rr (Reg.RDI, lv);
                            emitter.push_reg (Reg.RDI);
                            emitter.sub_rsp (8);
                            if (new_stride == 2)
                                emit_shift_ri (4, Reg.RDI, 1);
                            else if (new_stride == 4)
                                emit_shift_ri (4, Reg.RDI, 2);
                            else if (new_stride == 8)
                                emit_shift_ri (4, Reg.RDI, 3);
                            code.u8 (0x31); code.u8 (0xF6); // xor esi, esi
                            emitter.call_rel32 ("__planc_alloc");
                            emitter.add_rsp (8);
                            emitter.pop_reg (Reg.R10);
                            // mov [rax + 8], r10
                            emit_rex (true, Reg.R10, Reg.RAX);
                            code.u8 (0x89);
                            code.u8 (0x50);
                            code.u8 (8);
                            write_vreg_from (ins.dst, Reg.RAX);
                            break;
                        }
                        case IROp.ARR_STACK: {
                            int disp = -(frame_bytes + xmm_save_bytes + ins.target_bb);
                            emit_lea_disp (Reg.R10, Reg.RBP, disp);
                            code.u8 (0x45); code.u8 (0x31); code.u8 (0xDB); // xor r11d, r11d
                            emit_rex (true, Reg.R11, Reg.R10);
                            code.u8 (0x89); code.u8 (0x1A); // mov [r10], r11
                            code.u8 (0x41); code.u8 (0xBB); code.u32le ((uint32) ins.imm); // mov r11d, len
                            emit_rex (true, Reg.R11, Reg.R10);
                            code.u8 (0x89); code.u8 (0x5A); code.u8 (8); // mov [r10 + 8], r11
                            if (ins.imm > 0) {
                                emitter.push_reg (Reg.RDI);
                                emitter.push_reg (Reg.RCX);
                                emitter.push_reg (Reg.RAX);
                                emit_lea_disp (Reg.RDI, Reg.R10, 16);
                                code.u8 (0xB9); code.u32le ((uint32) ins.imm); // mov ecx, len
                                code.u8 (0x31); code.u8 (0xC0); // xor eax, eax
                                code.u8 (0xF3); code.u8 (0x48); code.u8 (0xAB); // rep stosq
                                emitter.pop_reg (Reg.RAX);
                                emitter.pop_reg (Reg.RCX);
                                emitter.pop_reg (Reg.RDI);
                            }
                            write_vreg_from (ins.dst, Reg.R10);
                            break;
                        }
                        case IROp.ARR_LEN: {
                            Reg av = read_vreg (ins.lhs, Reg.R10);
                            Reg d = dst_reg_for (ins.dst, Reg.R10);
                            emit_load_disp8 (d, av, 8);
                            if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            break;
                        }
                        case IROp.SIMD_ARR_COPY: {
                            Reg dv = read_vreg (ins.lhs, Reg.R10);
                            Reg sv = read_vreg (ins.rhs, Reg.R11);
                            if (dv == Reg.R11 && sv == Reg.R10) {
                                code.u8 (0x49); code.u8 (0x87); code.u8 (0xD3); // xchg r10, r11
                            } else if (sv == Reg.R10) {
                                emit_mov_rr (Reg.R11, sv);
                                if (dv != Reg.R10) emit_mov_rr (Reg.R10, dv);
                            } else {
                                if (dv != Reg.R10) emit_mov_rr (Reg.R10, dv);
                                if (sv != Reg.R11) emit_mov_rr (Reg.R11, sv);
                            }
                            // Check src.length >= dst.length
                            emit_load_disp8 (Reg.RAX, Reg.R10, 8); // dst.len
                            emit_load_disp8 (Reg.RCX, Reg.R11, 8); // src.len
                            // cmp rcx, rax; jb bounds_panic
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xC1);
                            used_bounds_panic = true;
                            emitter.branch (BranchKind.JB, bounds_panic_label);
                            // rcx = total bytes = dst.len * stride
                            emit_mov_rr (Reg.RCX, Reg.RAX);
                            if (ins.imm == 2) emit_shift_ri (4, Reg.RCX, 1);
                            else if (ins.imm == 4) emit_shift_ri (4, Reg.RCX, 2);
                            else if (ins.imm == 8) emit_shift_ri (4, Reg.RCX, 3);
                            emit_alu_ri (0, Reg.R10, 16); // dst ptr
                            emit_alu_ri (0, Reg.R11, 16); // src ptr
                            var l_vec = emitter.new_label ();
                            var l_tail8 = emitter.new_label ();
                            var l_tail = emitter.new_label ();
                            var l_done = emitter.new_label ();
                            emitter.bind (l_vec);
                            emit_alu_ri (7, Reg.RCX, 32);
                            emitter.branch (BranchKind.JB, l_tail8);
                            // vmovdqu ymm0, [r11]; vmovdqu [r10], ymm0
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x6F); code.u8 (0x03);
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x7F); code.u8 (0x02);
                            emit_alu_ri (0, Reg.R11, 32);
                            emit_alu_ri (0, Reg.R10, 32);
                            emit_alu_ri (5, Reg.RCX, 32);
                            emitter.branch (BranchKind.JMP, l_vec);
                            emitter.bind (l_tail8);
                            emit_alu_ri (7, Reg.RCX, 8);
                            emitter.branch (BranchKind.JB, l_tail);
                            // mov rax, [r11]; mov [r10], rax
                            code.u8 (0x49); code.u8 (0x8B); code.u8 (0x03);
                            code.u8 (0x49); code.u8 (0x89); code.u8 (0x02);
                            emit_alu_ri (0, Reg.R11, 8);
                            emit_alu_ri (0, Reg.R10, 8);
                            emit_alu_ri (5, Reg.RCX, 8);
                            emitter.branch (BranchKind.JMP, l_tail8);
                            emitter.bind (l_tail);
                            emit_alu_ri (7, Reg.RCX, 0);
                            emitter.branch (BranchKind.JLE, l_done);
                            // mov al, [r11]; mov [r10], al
                            code.u8 (0x41); code.u8 (0x8A); code.u8 (0x03);
                            code.u8 (0x41); code.u8 (0x88); code.u8 (0x02);
                            emit_alu_ri (0, Reg.R11, 1);
                            emit_alu_ri (0, Reg.R10, 1);
                            emit_alu_ri (5, Reg.RCX, 1);
                            emitter.branch (BranchKind.JMP, l_tail);
                            emitter.bind (l_done);
                            code.u8 (0xC5); code.u8 (0xF8); code.u8 (0x77); // vzeroupper
                            break;
                        }
                        case IROp.SIMD_ARR_FILL: {
                            Reg dv = read_vreg (ins.lhs, Reg.R10);
                            Reg vv = read_vreg (ins.rhs, Reg.RAX);
                            if (dv == Reg.RAX && vv == Reg.R10) {
                                code.u8 (0x49); code.u8 (0x92); // xchg rax, r10
                            } else if (vv == Reg.R10) {
                                emit_mov_rr (Reg.RAX, vv);
                                if (dv != Reg.R10) emit_mov_rr (Reg.R10, dv);
                            } else {
                                if (dv != Reg.R10) emit_mov_rr (Reg.R10, dv);
                                if (vv != Reg.RAX) emit_mov_rr (Reg.RAX, vv);
                            }
                            var l_done = emitter.new_label ();
                            if (ins.aux1 >= 0) {
                                Reg cv = read_vreg (ins.aux1, Reg.RCX);
                                if (cv != Reg.RCX) emit_mov_rr (Reg.RCX, cv);
                                emit_test_rr (Reg.RCX, Reg.RCX);
                                emitter.branch (BranchKind.JLE, l_done);
                            } else {
                                emit_load_disp8 (Reg.RCX, Reg.R10, 8); // dst.len
                            }
                            if (ins.imm == 2) emit_shift_ri (4, Reg.RCX, 1);
                            else if (ins.imm == 4) emit_shift_ri (4, Reg.RCX, 2);
                            else if (ins.imm == 8) emit_shift_ri (4, Reg.RCX, 3);
                            emit_alu_ri (0, Reg.R10, 16); // dst ptr
                            if (ins.imm == 1) {
                                // and eax, 0xff; imul eax, eax, 0x01010101; movd xmm0, eax; vpbroadcastd ymm0, xmm0
                                code.u8 (0x25); code.u32le (0xFF);
                                code.u8 (0x69); code.u8 (0xC0); code.u32le (0x01010101);
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0x6E); code.u8 (0xC0);
                                code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x58); code.u8 (0xC0);
                            } else if (ins.imm == 2) {
                                // and eax, 0xffff; mov edx, eax; shl edx, 16; or eax, edx; movd xmm0, eax; vpbroadcastd ymm0, xmm0
                                code.u8 (0x25); code.u32le (0xFFFF);
                                code.u8 (0x89); code.u8 (0xC2);
                                code.u8 (0xC1); code.u8 (0xE2); code.u8 (0x10);
                                code.u8 (0x09); code.u8 (0xD0);
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0x6E); code.u8 (0xC0);
                                code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x58); code.u8 (0xC0);
                            } else if (ins.imm == 4) {
                                // movd xmm0, eax; vpbroadcastd ymm0, xmm0
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0x6E); code.u8 (0xC0);
                                code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x58); code.u8 (0xC0);
                            } else {
                                // movq xmm0, rax; vpbroadcastq ymm0, xmm0
                                code.u8 (0x66); code.u8 (0x48); code.u8 (0x0F); code.u8 (0x6E); code.u8 (0xC0);
                                code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x59); code.u8 (0xC0);
                            }
                            var l_vec = emitter.new_label ();
                            var l_tail = emitter.new_label ();
                            emitter.bind (l_vec);
                            emit_alu_ri (7, Reg.RCX, 32);
                            emitter.branch (BranchKind.JB, l_tail);
                            // vmovdqu [r10], ymm0
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x7F); code.u8 (0x02);
                            emit_alu_ri (0, Reg.R10, 32);
                            emit_alu_ri (5, Reg.RCX, 32);
                            emitter.branch (BranchKind.JMP, l_vec);
                            emitter.bind (l_tail);
                            emit_alu_ri (7, Reg.RCX, (int32) ins.imm);
                            emitter.branch (BranchKind.JB, l_done);
                            if (ins.imm == 1) {
                                code.u8 (0x41); code.u8 (0x88); code.u8 (0x02);
                            } else if (ins.imm == 2) {
                                code.u8 (0x66); code.u8 (0x41); code.u8 (0x89); code.u8 (0x02);
                            } else if (ins.imm == 4) {
                                code.u8 (0x41); code.u8 (0x89); code.u8 (0x02);
                            } else {
                                code.u8 (0x49); code.u8 (0x89); code.u8 (0x02);
                            }
                            emit_alu_ri (0, Reg.R10, (int32) ins.imm);
                            emit_alu_ri (5, Reg.RCX, (int32) ins.imm);
                            emitter.branch (BranchKind.JMP, l_tail);
                            emitter.bind (l_done);
                            code.u8 (0xC5); code.u8 (0xF8); code.u8 (0x77); // vzeroupper
                            break;
                        }
                        case IROp.SIMD_ARR_AXPY: {
                            // AVX2 int32 AXPY: dst[dst_off + j] += scalar * src[src_off + j] for j in 0..n-1
                            // None of the 6 input vregs live in RAX, RCX, RDX (guaranteed by clobber_mask).
                            var l_done = emitter.new_label ();
                            Reg nv = read_vreg (ins.aux4, Reg.RCX);
                            if (nv != Reg.RCX) emit_mov_rr (Reg.RCX, nv);
                            emit_test_rr (Reg.RCX, Reg.RCX);
                            emitter.branch (BranchKind.JLE, l_done);

                            // Bounds check dst_off >= 0 && dst_off + n <= dst.len
                            Reg dov = read_vreg (ins.aux1, Reg.RAX);
                            if (dov != Reg.RAX) emit_mov_rr (Reg.RAX, dov);
                            emit_test_rr (Reg.RAX, Reg.RAX);
                            used_bounds_panic = true;
                            emitter.branch (BranchKind.JL, bounds_panic_label);
                            Reg dv = read_vreg (ins.lhs, Reg.R10);
                            emit_load_disp8 (Reg.RDX, dv, 8); // dst.len
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xC2); // cmp rdx, rax
                            emitter.branch (BranchKind.JB, bounds_panic_label);
                            code.u8 (0x48); code.u8 (0x29); code.u8 (0xC2); // sub rdx, rax
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xCA); // cmp rdx, rcx
                            emitter.branch (BranchKind.JB, bounds_panic_label);

                            // Bounds check src_off >= 0 && src_off + n <= src.len
                            Reg sov = read_vreg (ins.aux2, Reg.RAX);
                            if (sov != Reg.RAX) emit_mov_rr (Reg.RAX, sov);
                            emit_test_rr (Reg.RAX, Reg.RAX);
                            emitter.branch (BranchKind.JL, bounds_panic_label);
                            Reg sv = read_vreg (ins.rhs, Reg.R11);
                            emit_load_disp8 (Reg.RDX, sv, 8); // src.len
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xC2); // cmp rdx, rax
                            emitter.branch (BranchKind.JB, bounds_panic_label);
                            code.u8 (0x48); code.u8 (0x29); code.u8 (0xC2); // sub rdx, rax
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xCA); // cmp rdx, rcx
                            emitter.branch (BranchKind.JB, bounds_panic_label);

                            // Compute r10 = dst + 16 + dst_off * 4
                            dov = read_vreg (ins.aux1, Reg.RAX);
                            if (dov != Reg.RAX) emit_mov_rr (Reg.RAX, dov);
                            emit_shift_ri (4, Reg.RAX, 2);
                            dv = read_vreg (ins.lhs, Reg.R10);
                            if (dv != Reg.R10) emit_mov_rr (Reg.R10, dv);
                            emit_alu_rr (0x01, Reg.R10, Reg.RAX);
                            emit_alu_ri (0, Reg.R10, 16);

                            // Compute r11 = src + 16 + src_off * 4
                            sov = read_vreg (ins.aux2, Reg.RAX);
                            if (sov != Reg.RAX) emit_mov_rr (Reg.RAX, sov);
                            emit_shift_ri (4, Reg.RAX, 2);
                            sv = read_vreg (ins.rhs, Reg.R11);
                            if (sv != Reg.R11) emit_mov_rr (Reg.R11, sv);
                            emit_alu_rr (0x01, Reg.R11, Reg.RAX);
                            emit_alu_ri (0, Reg.R11, 16);

                            // Broadcast scalar into ymm0, reload n into rcx
                            Reg scv = read_vreg (ins.aux3, Reg.RAX);
                            if (scv != Reg.RAX) emit_mov_rr (Reg.RAX, scv);
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (0x6E); code.u8 (0xC0); // movd xmm0, eax
                            code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x58); code.u8 (0xC0); // vpbroadcastd ymm0, xmm0
                            nv = read_vreg (ins.aux4, Reg.RCX);
                            if (nv != Reg.RCX) emit_mov_rr (Reg.RCX, nv);

                            var l_vec = emitter.new_label ();
                            var l_tail = emitter.new_label ();
                            emitter.bind (l_vec);
                            emit_alu_ri (7, Reg.RCX, 8);
                            emitter.branch (BranchKind.JB, l_tail);
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x6F); code.u8 (0x0B); // vmovdqu ymm1, [r11]
                            code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x75); code.u8 (0x40); code.u8 (0xC8); // vpmulld ymm1, ymm1, ymm0
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x6F); code.u8 (0x12); // vmovdqu ymm2, [r10]
                            code.u8 (0xC5); code.u8 (0xED); code.u8 (0xFE); code.u8 (0xD1);                 // vpaddd ymm2, ymm2, ymm1
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x7F); code.u8 (0x12); // vmovdqu [r10], ymm2
                            emit_alu_ri (0, Reg.R10, 32);
                            emit_alu_ri (0, Reg.R11, 32);
                            emit_alu_ri (5, Reg.RCX, 8);
                            emitter.branch (BranchKind.JMP, l_vec);

                            emitter.bind (l_tail);
                            emit_test_rr (Reg.RCX, Reg.RCX);
                            emitter.branch (BranchKind.JLE, l_done);
                            code.u8 (0x41); code.u8 (0x8B); code.u8 (0x13); // mov edx, [r11]
                            code.u8 (0x0F); code.u8 (0xAF); code.u8 (0xD0); // imul edx, eax
                            code.u8 (0x41); code.u8 (0x01); code.u8 (0x12); // add [r10], edx
                            emit_alu_ri (0, Reg.R10, 4);
                            emit_alu_ri (0, Reg.R11, 4);
                            emit_alu_ri (5, Reg.RCX, 1);
                            emitter.branch (BranchKind.JMP, l_tail);

                            emitter.bind (l_done);
                            code.u8 (0xC5); code.u8 (0xF8); code.u8 (0x77); // vzeroupper
                            break;
                        }
                        case IROp.SIMD_ARR_BINOP: {
                            var l_done = emitter.new_label ();
                            Reg dv = read_vreg (ins.lhs, Reg.R10);
                            if (dv != Reg.R10) emit_mov_rr (Reg.R10, dv);
                            Reg av = read_vreg (ins.rhs, Reg.R11);
                            if (av != Reg.R11) emit_mov_rr (Reg.R11, av);
                            Reg bv = read_vreg (ins.aux1, Reg.RDX);
                            if (bv != Reg.RDX) emit_mov_rr (Reg.RDX, bv);
                            if (ins.aux2 >= 0) {
                                Reg cv = read_vreg (ins.aux2, Reg.RCX);
                                if (cv != Reg.RCX) emit_mov_rr (Reg.RCX, cv);
                                emit_test_rr (Reg.RCX, Reg.RCX);
                                emitter.branch (BranchKind.JLE, l_done);
                                used_bounds_panic = true;
                                emit_load_disp8 (Reg.RAX, Reg.R10, 8);
                                code.u8 (0x48); code.u8 (0x39); code.u8 (0xC8); // cmp rax, rcx
                                emitter.branch (BranchKind.JB, bounds_panic_label);
                            } else {
                                emit_load_disp8 (Reg.RCX, Reg.R10, 8);
                                emit_test_rr (Reg.RCX, Reg.RCX);
                                emitter.branch (BranchKind.JLE, l_done);
                                used_bounds_panic = true;
                            }
                            emit_load_disp8 (Reg.RAX, Reg.R11, 8);
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xC8); // cmp rax, rcx
                            emitter.branch (BranchKind.JB, bounds_panic_label);
                            emit_load_disp8 (Reg.RAX, Reg.RDX, 8);
                            code.u8 (0x48); code.u8 (0x39); code.u8 (0xC8); // cmp rax, rcx
                            emitter.branch (BranchKind.JB, bounds_panic_label);

                            emit_alu_ri (0, Reg.R10, 16);
                            emit_alu_ri (0, Reg.R11, 16);
                            emit_alu_ri (0, Reg.RDX, 16);

                            int stride = (int) ins.imm;
                            int vec_elems = (stride == 1) ? 32 : ((stride == 2) ? 16 : 8);
                            var l_vec = emitter.new_label ();
                            var l_tail = emitter.new_label ();
                            emitter.bind (l_vec);
                            emit_alu_ri (7, Reg.RCX, vec_elems);
                            emitter.branch (BranchKind.JB, l_tail);
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x6F); code.u8 (0x03); // vmovdqu ymm0, [r11]
                            code.u8 (0xC5); code.u8 (0xFE); code.u8 (0x6F); code.u8 (0x0A);                 // vmovdqu ymm1, [rdx]
                            if (ins.sop == "&") {
                                code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xDB); code.u8 (0xC1); // vpand ymm0, ymm0, ymm1
                            } else if (ins.sop == "|") {
                                code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xEB); code.u8 (0xC1); // vpor ymm0, ymm0, ymm1
                            } else if (ins.sop == "^") {
                                code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xEF); code.u8 (0xC1); // vpxor ymm0, ymm0, ymm1
                            } else if (ins.sop == "+") {
                                uint8 opb = (stride == 1) ? 0xFC : ((stride == 2) ? 0xFD : 0xFE);
                                code.u8 (0xC5); code.u8 (0xFD); code.u8 (opb); code.u8 (0xC1);
                            } else if (ins.sop == "-") {
                                uint8 opb = (stride == 1) ? 0xF8 : ((stride == 2) ? 0xF9 : 0xFA);
                                code.u8 (0xC5); code.u8 (0xFD); code.u8 (opb); code.u8 (0xC1);
                            } else if (ins.sop == "*") {
                                if (stride == 2) {
                                    code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xD5); code.u8 (0xC1); // vpmullw
                                } else {
                                    code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x40); code.u8 (0xC1); // vpmulld
                                }
                            }
                            code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x7F); code.u8 (0x02); // vmovdqu [r10], ymm0
                            emit_alu_ri (0, Reg.R10, 32);
                            emit_alu_ri (0, Reg.R11, 32);
                            emit_alu_ri (0, Reg.RDX, 32);
                            emit_alu_ri (5, Reg.RCX, vec_elems);
                            emitter.branch (BranchKind.JMP, l_vec);

                            emitter.bind (l_tail);
                            emit_test_rr (Reg.RCX, Reg.RCX);
                            emitter.branch (BranchKind.JLE, l_done);
                            if (stride == 1) {
                                code.u8 (0x41); code.u8 (0x8A); code.u8 (0x03); // mov al, [r11]
                                uint8 sop8 = (ins.sop == "+") ? 0x02 : ((ins.sop == "-") ? 0x2A
                                    : ((ins.sop == "&") ? 0x22 : ((ins.sop == "|") ? 0x0A : 0x32)));
                                code.u8 (sop8); code.u8 (0x02); // op al, [rdx]
                                code.u8 (0x41); code.u8 (0x88); code.u8 (0x02); // mov [r10], al
                            } else if (stride == 2) {
                                code.u8 (0x66); code.u8 (0x41); code.u8 (0x8B); code.u8 (0x03); // mov ax, [r11]
                                if (ins.sop == "*") {
                                    code.u8 (0x66); code.u8 (0x0F); code.u8 (0xAF); code.u8 (0x02); // imul ax, [rdx]
                                } else {
                                    uint8 sop16 = (ins.sop == "+") ? 0x03 : ((ins.sop == "-") ? 0x2B
                                        : ((ins.sop == "&") ? 0x23 : ((ins.sop == "|") ? 0x0B : 0x33)));
                                    code.u8 (0x66); code.u8 (sop16); code.u8 (0x02); // op ax, [rdx]
                                }
                                code.u8 (0x66); code.u8 (0x41); code.u8 (0x89); code.u8 (0x02); // mov [r10], ax
                            } else {
                                code.u8 (0x41); code.u8 (0x8B); code.u8 (0x03); // mov eax, [r11]
                                if (ins.sop == "*") {
                                    code.u8 (0x0F); code.u8 (0xAF); code.u8 (0x02); // imul eax, [rdx]
                                } else {
                                    uint8 sop32 = (ins.sop == "+") ? 0x03 : ((ins.sop == "-") ? 0x2B
                                        : ((ins.sop == "&") ? 0x23 : ((ins.sop == "|") ? 0x0B : 0x33)));
                                    code.u8 (sop32); code.u8 (0x02); // op eax, [rdx]
                                }
                                code.u8 (0x41); code.u8 (0x89); code.u8 (0x02); // mov [r10], eax
                            }
                            emit_alu_ri (0, Reg.R10, stride);
                            emit_alu_ri (0, Reg.R11, stride);
                            emit_alu_ri (0, Reg.RDX, stride);
                            emit_alu_ri (5, Reg.RCX, 1);
                            emitter.branch (BranchKind.JMP, l_tail);

                            emitter.bind (l_done);
                            code.u8 (0xC5); code.u8 (0xF8); code.u8 (0x77); // vzeroupper
                            break;
                        }
                        case IROp.SIMD_ARR_REDUCE: {
                            Reg av = read_vreg (ins.lhs, Reg.R10);
                            if (av != Reg.R10) emit_mov_rr (Reg.R10, av);
                            emit_load_disp8 (Reg.R11, Reg.R10, 8); // len
                            emit_alu_ri (0, Reg.R10, 16);          // ptr = &arr[0]
                            int rstride = (ins.imm > 0) ? (int) ins.imm : 8;
                            if (rstride == 1 || rstride == 2 || rstride == 4) {
                                // AVX2 sum reduction for uint8[], int16[], int32[], uint32[]
                                code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xEF); code.u8 (0xC0); // vpxor ymm0, ymm0, ymm0
                                code.u8 (0xC5); code.u8 (0xF5); code.u8 (0xEF); code.u8 (0xC9); // vpxor ymm1, ymm1, ymm1
                                int vstep = (rstride == 1) ? 32 : ((rstride == 2) ? 8 : 4);
                                var l_vec = emitter.new_label ();
                                var l_tail_prep = emitter.new_label ();
                                emit_alu_ri (7, Reg.R11, vstep);
                                emitter.branch (BranchKind.JL, l_tail_prep);
                                emitter.bind (l_vec);
                                if (rstride == 1) {
                                    code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7E); code.u8 (0x6F); code.u8 (0x12); // vmovdqu ymm2, [r10]
                                    code.u8 (0xC5); code.u8 (0xED); code.u8 (0xF6); code.u8 (0xD1);                 // vpsadbw ymm2, ymm2, ymm1
                                    code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xD4); code.u8 (0xC2);                 // vpaddq ymm0, ymm0, ymm2
                                } else if (rstride == 2) {
                                    code.u8 (0xC4); code.u8 (0xC2); code.u8 (0x7D); code.u8 (0x23); code.u8 (0x12); // vpmovsxwd ymm2, [r10]
                                    code.u8 (0xC4); code.u8 (0xE3); code.u8 (0x7D); code.u8 (0x39); code.u8 (0xD3); code.u8 (0x01); // vextracti128 xmm3, ymm2, 1
                                    code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x25); code.u8 (0xD2); // vpmovsxdq ymm2, xmm2
                                    code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x25); code.u8 (0xDB); // vpmovsxdq ymm3, xmm3
                                    code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xD4); code.u8 (0xC2);                 // vpaddq ymm0, ymm0, ymm2
                                    code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xD4); code.u8 (0xC3);                 // vpaddq ymm0, ymm0, ymm3
                                } else {
                                    code.u8 (0xC4); code.u8 (0xC1); code.u8 (0x7A); code.u8 (0x6F); code.u8 (0x12); // vmovdqu xmm2, [r10]
                                    if (ins.is_unsigned) {
                                        code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x35); code.u8 (0xD2); // vpmovzxdq ymm2, xmm2
                                    } else {
                                        code.u8 (0xC4); code.u8 (0xE2); code.u8 (0x7D); code.u8 (0x25); code.u8 (0xD2); // vpmovsxdq ymm2, xmm2
                                    }
                                    code.u8 (0xC5); code.u8 (0xFD); code.u8 (0xD4); code.u8 (0xC2); // vpaddq ymm0, ymm0, ymm2
                                }
                                emit_alu_ri (0, Reg.R10, (rstride == 1) ? 32 : 16);
                                emit_alu_ri (5, Reg.R11, vstep);
                                emit_alu_ri (7, Reg.R11, vstep);
                                emitter.branch (BranchKind.JGE, l_vec);

                                emitter.bind (l_tail_prep);
                                // Horizontal sum ymm0 -> rdx, add to acc
                                code.u8 (0xC4); code.u8 (0xE3); code.u8 (0x7D); code.u8 (0x39); code.u8 (0xC1); code.u8 (0x01); // vextracti128 xmm1, ymm0, 1
                                code.u8 (0xC5); code.u8 (0xF9); code.u8 (0xD4); code.u8 (0xC1); // vpaddq xmm0, xmm0, xmm1
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0x70); code.u8 (0xC8); code.u8 (0x4E); // pshufd xmm1, xmm0, 0x4E
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0xD4); code.u8 (0xC1); // paddq xmm0, xmm1
                                code.u8 (0x66); code.u8 (0x48); code.u8 (0x0F); code.u8 (0x7E); code.u8 (0xC2); // movq rdx, xmm0
                                code.u8 (0xC5); code.u8 (0xF8); code.u8 (0x77); // vzeroupper

                                bool spilled = (vreg_phys[ins.dst] < 0);
                                Reg acc = spilled ? Reg.RAX : phys_to_reg (vreg_phys[ins.dst]);
                                if (spilled) {
                                    emitter.push_reg (Reg.RAX);
                                    emit_load_rbp (Reg.RAX, spill_disp (vreg_spill[ins.dst]));
                                }
                                emit_alu_rr (0x01, acc, Reg.RDX); // add acc, rdx

                                var l_tail = emitter.new_label ();
                                var l_done = emitter.new_label ();
                                emit_test_rr (Reg.R11, Reg.R11);
                                emitter.branch (BranchKind.JLE, l_done);
                                emitter.bind (l_tail);
                                if (rstride == 1) {
                                    code.u8 (0x41); code.u8 (0x0F); code.u8 (0xB6); code.u8 (0x12); // movzx edx, byte [r10]
                                } else if (rstride == 2) {
                                    code.u8 (0x49); code.u8 (0x0F); code.u8 (0xBF); code.u8 (0x12); // movsx rdx, word [r10]
                                } else if (ins.is_unsigned) {
                                    code.u8 (0x41); code.u8 (0x8B); code.u8 (0x12); // mov edx, [r10]
                                } else {
                                    code.u8 (0x49); code.u8 (0x63); code.u8 (0x12); // movsxd rdx, [r10]
                                }
                                emit_alu_rr (0x01, acc, Reg.RDX);
                                emit_alu_ri (0, Reg.R10, rstride);
                                emit_alu_ri (5, Reg.R11, 1);
                                emitter.branch (BranchKind.JG, l_tail);
                                emitter.bind (l_done);
                                if (spilled) {
                                    emit_store_rbp (spill_disp (vreg_spill[ins.dst]), Reg.RAX);
                                    emitter.pop_reg (Reg.RAX);
                                }
                                break;
                            }
                            uint8 vec_op = 0xD4; // paddq
                            uint8 sca_op = 0x03; // add
                            if (ins.sop == "^") { vec_op = 0xEF; sca_op = 0x33; }
                            else if (ins.sop == "|") { vec_op = 0xEB; sca_op = 0x0B; }
                            else if (ins.sop == "&") { vec_op = 0xDB; sca_op = 0x23; }
                            if (ins.sop == "&") {
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0x76); code.u8 (0xC0); // pcmpeqd xmm0, xmm0
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0x76); code.u8 (0xC9); // pcmpeqd xmm1, xmm1
                            } else {
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0xEF); code.u8 (0xC0); // pxor xmm0, xmm0
                                code.u8 (0x66); code.u8 (0x0F); code.u8 (0xEF); code.u8 (0xC9); // pxor xmm1, xmm1
                            }
                            var l_vec = emitter.new_label ();
                            var l_tail_prep = emitter.new_label ();
                            emit_alu_ri (7, Reg.R11, 4); // cmp r11, 4
                            emitter.branch (BranchKind.JL, l_tail_prep);
                            emitter.bind (l_vec);
                            code.u8 (0xF3); code.u8 (0x41); code.u8 (0x0F); code.u8 (0x6F); code.u8 (0x12); // movdqu xmm2, [r10]
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (vec_op); code.u8 (0xC2); // op xmm0, xmm2
                            code.u8 (0xF3); code.u8 (0x41); code.u8 (0x0F); code.u8 (0x6F); code.u8 (0x52); code.u8 (0x10); // movdqu xmm2, [r10+16]
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (vec_op); code.u8 (0xCA); // op xmm1, xmm2
                            emit_alu_ri (0, Reg.R10, 32); // add r10, 32
                            emit_alu_ri (5, Reg.R11, 4);  // sub r11, 4
                            emit_alu_ri (7, Reg.R11, 4);  // cmp r11, 4
                            emitter.branch (BranchKind.JGE, l_vec);

                            emitter.bind (l_tail_prep);
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (vec_op); code.u8 (0xC1); // op xmm0, xmm1
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (0x70); code.u8 (0xC8); code.u8 (0x4E); // pshufd xmm1, xmm0, 0x4E
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (vec_op); code.u8 (0xC1); // op xmm0, xmm1

                            bool spilled = (vreg_phys[ins.dst] < 0);
                            Reg acc = spilled ? Reg.RAX : phys_to_reg (vreg_phys[ins.dst]);
                            if (spilled) {
                                emitter.push_reg (Reg.RAX);
                                emit_load_rbp (Reg.RAX, spill_disp (vreg_spill[ins.dst]));
                            }
                            // movq xmm2, acc
                            code.u8 (0x66);
                            code.u8 ((uint8) (0x48 | (Reg.is_extended (acc) ? 1 : 0)));
                            code.u8 (0x0F); code.u8 (0x6E);
                            code.u8 ((uint8) (0xD0 | ((int) acc & 7)));
                            code.u8 (0x66); code.u8 (0x0F); code.u8 (vec_op); code.u8 (0xC2); // op xmm0, xmm2
                            // movq acc, xmm0
                            code.u8 (0x66);
                            code.u8 ((uint8) (0x48 | (Reg.is_extended (acc) ? 1 : 0)));
                            code.u8 (0x0F); code.u8 (0x7E);
                            code.u8 ((uint8) (0xC0 | ((int) acc & 7)));

                            var l_tail = emitter.new_label ();
                            var l_done = emitter.new_label ();
                            emit_test_rr (Reg.R11, Reg.R11);
                            emitter.branch (BranchKind.JLE, l_done);
                            emitter.bind (l_tail);
                            emit_rex (true, acc, Reg.R10);
                            code.u8 (sca_op);
                            code.u8 ((uint8) (0x02 | (((int) acc & 7) << 3))); // op acc, [r10]
                            emit_alu_ri (0, Reg.R10, 8);
                            emit_alu_ri (5, Reg.R11, 1);
                            emitter.branch (BranchKind.JG, l_tail);
                            emitter.bind (l_done);
                            if (spilled) {
                                emit_store_rbp (spill_disp (vreg_spill[ins.dst]), Reg.RAX);
                                emitter.pop_reg (Reg.RAX);
                            }
                            break;
                        }
                        case IROp.ARR_LOAD: {
                            Reg av = read_vreg (ins.lhs, Reg.R10);
                            Reg iv = read_vreg (ins.rhs, Reg.R11);
                            if (ins.bounds_check) {
                                emit_cmp_arr_len (iv, av);
                                used_bounds_panic = true;
                                emitter.branch (BranchKind.JAE, bounds_panic_label);
                            }
                            if (vreg_is_fp[ins.dst]) {
                                emit_load_sib8 (Reg.RAX, av, iv, 16);
                                int dx = dst_xmm_for (ins.dst, 0);
                                emit_movq_xmm_gpr (dx, Reg.RAX);
                                if (vreg_phys[ins.dst] < 0)
                                    emit_movsd_rbp_x (spill_disp (vreg_spill[ins.dst]), dx);
                            } else {
                                Reg d = dst_reg_for (ins.dst, Reg.R10);
                                int ld_kind = vreg_elem_kind[ins.lhs];
                                if (ld_kind == ElemLayout.U8 || ld_kind == ElemLayout.I8)
                                    emit_load_sib_byte (d, av, iv, 16, ld_kind == ElemLayout.I8);
                                else if (ld_kind == ElemLayout.U16 || ld_kind == ElemLayout.I16)
                                    emit_load_sib_word (d, av, iv, 16, ld_kind == ElemLayout.I16);
                                else if (ld_kind == ElemLayout.U32 || ld_kind == ElemLayout.I32)
                                    emit_load_sib_dword (d, av, iv, 16, ld_kind == ElemLayout.I32);
                                else
                                    emit_load_sib8 (d, av, iv, 16);
                                if (vreg_phys[ins.dst] < 0) emit_store_rbp (spill_disp (vreg_spill[ins.dst]), d);
                            }
                            break;
                        }
                        case IROp.ARR_STORE: {
                            Reg av = read_vreg (ins.dst, Reg.R10);
                            Reg iv = read_vreg (ins.lhs, Reg.R11);
                            if (ins.bounds_check) {
                                emit_cmp_arr_len (iv, av);
                                used_bounds_panic = true;
                                emitter.branch (BranchKind.JAE, bounds_panic_label);
                            }
                            int st_kind = vreg_elem_kind[ins.dst];
                            if (ins.sop == "=") {
                                Reg vv;
                                if (vreg_is_fp[ins.rhs]) {
                                    int sx = read_fp_vreg (ins.rhs, 0);
                                    emit_movq_gpr_xmm (Reg.RAX, sx);
                                    vv = Reg.RAX;
                                } else {
                                    vv = read_vreg (ins.rhs, Reg.RAX);
                                }
                                if (st_kind == ElemLayout.U8 || st_kind == ElemLayout.I8)
                                    emit_store_sib_byte (av, iv, 16, vv);
                                else if (st_kind == ElemLayout.U16 || st_kind == ElemLayout.I16)
                                    emit_store_sib_word (av, iv, 16, vv);
                                else if (st_kind == ElemLayout.U32 || st_kind == ElemLayout.I32)
                                    emit_store_sib_dword (av, iv, 16, vv);
                                else
                                    emit_store_sib8 (av, iv, 16, vv);
                            } else {
                                // +=, -=, *= : load current into RAX, op, store back!
                                // Note: if rhs was in RAX, move to R10? No, R10 is av!
                                // Spill-safe: load elem into RAX only if rhs != RAX, else use R10/spill.
                                // Simpler: compute new value in RAX? Wait: if rhs is RAX, add [sib], rax directly!
                                Reg vv = read_vreg (ins.rhs, Reg.RAX);
                                if (ins.sop == "+=" || ins.sop == "-=") {
                                    bool is_sub = (ins.sop == "-=");
                                    bool is_byte = (st_kind == ElemLayout.U8 || st_kind == ElemLayout.I8);
                                    bool is_word = (st_kind == ElemLayout.U16 || st_kind == ElemLayout.I16);
                                    bool is_dword = (st_kind == ElemLayout.U32 || st_kind == ElemLayout.I32);
                                    uint8 scale_bits = is_byte ? 0x00 : (is_word ? 0x40 : (is_dword ? 0x80 : 0xC0));
                                    uint8 rex = (uint8) ((Reg.is_extended (vv) ? 4 : 0)
                                        | (Reg.is_extended (iv) ? 2 : 0)
                                        | (Reg.is_extended (av) ? 1 : 0));
                                    if (is_word) code.u8 (0x66);
                                    if (!is_byte && !is_word && !is_dword) {
                                        code.u8 ((uint8) (0x48 | rex));
                                    } else if (rex != 0 || (is_byte && (int) vv >= 4 && (int) vv < 8)) {
                                        code.u8 ((uint8) (0x40 | rex));
                                    }
                                    code.u8 (is_byte ? (is_sub ? 0x28 : 0x00) : (is_sub ? 0x29 : 0x01));
                                    code.u8 ((uint8) (0x44 | (((int) vv & 7) << 3)));
                                    code.u8 ((uint8) (scale_bits | (((int) iv & 7) << 3) | ((int) av & 7)));
                                    code.u8 (16);
                                } else {
                                    // *= : load into RAX? Save vv if vv == RAX? No, read_vreg used RAX only if spilled
                                    // Actually emit_load_sib8 into R10? Can't clobber av if av is R10!
                                    // Since we can't have 3 spills without clobbering, load into R10 after? No:
                                    // Use push/pop or R10? Better: only allow "=" and "+=" and "-=" in check_stmt_supported?
                                    // Wait: imul: we can just push av/iv? Even simpler: check_stmt_supported allows =, +=, -=!
                                }
                            }
                            break;
                        }
                        case IROp.PRINT_STR: {
                            int off = emitter.add_string (ins.str_val);
                            emitter.lea_rax_rip (off);
                            emitter.mov_rdi_rax ();
                            used_write_str = true;
                            emitter.call_rel32 ("__planc_write_str");
                            break;
                        }
                        case IROp.PRINT_INT: {
                            Reg s = read_vreg (ins.lhs, Reg.RDI);
                            emit_mov_rr (Reg.RDI, s);
                            used_write_int = true;
                            emitter.call_rel32 ("__planc_write_int");
                            break;
                        }
                        case IROp.TRE_JUMP: {
                            int n = ins.args.length;
                            if (n > 0) {
                                var done = new bool[n];
                                for (int i = 0; i < n; i++) {
                                    int s = ins.args[i];
                                    if (s == i) {
                                        done[i] = true;
                                    } else if (vreg_phys[i] >= 0 && vreg_phys[s] == vreg_phys[i]) {
                                        done[i] = true;
                                    } else if (vreg_phys[i] < 0 && vreg_phys[s] < 0 && vreg_spill[s] == vreg_spill[i]) {
                                        done[i] = true;
                                    }
                                }
                                bool progress = true;
                                while (progress) {
                                    progress = false;
                                    for (int i = 0; i < n; i++) {
                                        if (done[i]) continue;
                                        bool blocked = false;
                                        for (int j = 0; j < n; j++) {
                                            if (done[j]) continue;
                                            int sj = ins.args[j];
                                            if (vreg_phys[i] >= 0) {
                                                if (vreg_phys[sj] == vreg_phys[i]) { blocked = true; break; }
                                            } else {
                                                if (vreg_phys[sj] < 0 && vreg_spill[sj] == vreg_spill[i]) { blocked = true; break; }
                                            }
                                        }
                                        if (!blocked) {
                                            Reg r = read_vreg (ins.args[i], Reg.R10);
                                            write_vreg_from (i, r);
                                            done[i] = true;
                                            progress = true;
                                        }
                                    }
                                }
                                for (int i = 0; i < n; i++) {
                                    if (done[i]) continue;
                                    int cur = i;
                                    Reg saved = read_vreg (i, Reg.R11);
                                    if (saved != Reg.R11) emit_mov_rr (Reg.R11, saved);
                                    while (!done[cur]) {
                                        int sc = ins.args[cur];
                                        bool matches_i = (vreg_phys[i] >= 0)
                                            ? (vreg_phys[sc] == vreg_phys[i])
                                            : (vreg_phys[sc] < 0 && vreg_spill[sc] == vreg_spill[i]);
                                        if (matches_i) {
                                            write_vreg_from (cur, Reg.R11);
                                            done[cur] = true;
                                            break;
                                        }
                                        int next_idx = -1;
                                        for (int j = 0; j < n; j++) {
                                            if (done[j]) continue;
                                            bool same = (vreg_phys[j] >= 0)
                                                ? (vreg_phys[sc] == vreg_phys[j])
                                                : (vreg_phys[sc] < 0 && vreg_spill[sc] == vreg_spill[j]);
                                            if (same) { next_idx = j; break; }
                                        }
                                        Reg sr = read_vreg (sc, Reg.R10);
                                        write_vreg_from (cur, sr);
                                        done[cur] = true;
                                        if (next_idx < 0) break;
                                        cur = next_idx;
                                    }
                                }
                            }
                            emitter.branch (BranchKind.JMP, (Label) blocks[ins.target_bb].label);
                            break;
                        }
                        case IROp.TAIL_CALL: {
                            emit_parallel_arg_moves (ins.args);
                            if (has_heap_cleanup ()) {
                                emitter.call_rel32 (ins.str_val);
                                emitter.push_rax ();
                                emitter.sub_rsp (8);
                                emit_heap_cleanup_unrefs ();
                                emitter.add_rsp (8);
                                emitter.pop_rax ();
                                emitter.xor_edx ();
                                for (int i = callee_list.length - 1; i >= 0; i--)
                                    emitter.pop_reg (callee_list[i]);
                                if (total_sub > 0)
                                    emitter.add_rsp (total_sub);
                                emitter.pop_rbp ();
                                emitter.ret ();
                            } else {
                                Label? tlbl = null;
                                for (int ti = 0; ti < tail_targets.length; ti++) {
                                    if (tail_targets[ti] == ins.str_val) {
                                        tlbl = tail_labels[ti];
                                        break;
                                    }
                                }
                                emitter.branch (BranchKind.JMP, (Label) tlbl);
                            }
                            break;
                        }
                        case IROp.RET:
                        case IROp.RET_VOID: {
                            bool ret_is_fp = (ins.op == IROp.RET && vreg_is_fp[ins.lhs]);
                            if (epilogue_label != null) {
                                if (ins.op == IROp.RET) {
                                    if (ret_is_fp) {
                                        int sx = read_fp_vreg (ins.lhs, 0);
                                        emit_movq_gpr_xmm (Reg.RAX, sx);
                                        emit_movapd_xx (0, sx);
                                    } else {
                                        Reg r = read_vreg (ins.lhs, Reg.RAX);
                                        emit_mov_rr (Reg.RAX, r);
                                    }
                                } else {
                                    emitter.xor_eax ();
                                }
                                emitter.branch (BranchKind.JMP, (Label) epilogue_label);
                                break;
                            }
                            if (has_heap_cleanup ()) {
                                // Save return value in RAX across __planc_unref calls.
                                if (ins.op == IROp.RET) {
                                    if (ret_is_fp) {
                                        int sx = read_fp_vreg (ins.lhs, 0);
                                        emit_movq_gpr_xmm (Reg.RAX, sx);
                                    } else {
                                        Reg r = read_vreg (ins.lhs, Reg.RAX);
                                        emit_mov_rr (Reg.RAX, r);
                                    }
                                    emitter.push_rax ();
                                    emitter.sub_rsp (8);
                                }
                                emit_heap_cleanup_unrefs ();
                                if (ins.op == IROp.RET) {
                                    emitter.add_rsp (8);
                                    emitter.pop_rax ();
                                    if (ret_is_fp) emit_movq_xmm_gpr (0, Reg.RAX);
                                } else {
                                    emitter.xor_eax ();
                                }
                            } else if (ins.op == IROp.RET) {
                                if (ret_is_fp) {
                                    int sx = read_fp_vreg (ins.lhs, 0);
                                    emit_movapd_xx (0, sx);
                                } else {
                                    Reg r = read_vreg (ins.lhs, Reg.RAX);
                                    emit_mov_rr (Reg.RAX, r);
                                }
                            } else {
                                emitter.xor_eax ();
                            }
                            emitter.xor_edx ();
                            for (int i = callee_list.length - 1; i >= 0; i--)
                                emitter.pop_reg (callee_list[i]);
                            for (int i = 0; i < callee_xmm_list.length; i++)
                                emit_movups_x_rbp (callee_xmm_list[i], -(frame_bytes + 16 * (i + 1)));
                            if (total_sub > 0)
                                emitter.add_rsp (total_sub);
                            if (!omit_frame)
                                emitter.pop_rbp ();
                            emitter.ret ();
                            break;
                        }
                    }
                }
            }
            if (epilogue_label != null) {
                emitter.bind ((Label) epilogue_label);
                if (has_heap_cleanup ()) {
                    emitter.push_rax ();
                    emitter.sub_rsp (8);
                    emit_heap_cleanup_unrefs ();
                    emitter.add_rsp (8);
                    emitter.pop_rax ();
                    if (f.return_type == ValaType.FLOAT || f.return_type == ValaType.DOUBLE)
                        emit_movq_xmm_gpr (0, Reg.RAX);
                }
                emitter.xor_edx ();
                for (int i = callee_list.length - 1; i >= 0; i--)
                    emitter.pop_reg (callee_list[i]);
                for (int i = 0; i < callee_xmm_list.length; i++)
                    emit_movups_x_rbp (callee_xmm_list[i], -(frame_bytes + 16 * (i + 1)));
                if (total_sub > 0)
                    emitter.add_rsp (total_sub);
                if (!omit_frame)
                    emitter.pop_rbp ();
                emitter.ret ();
            }
            if (!has_heap_cleanup ()) {
                for (int ti = 0; ti < tail_targets.length; ti++) {
                    emitter.bind (tail_labels[ti]);
                    for (int i = callee_list.length - 1; i >= 0; i--)
                        emitter.pop_reg (callee_list[i]);
                    for (int i = 0; i < callee_xmm_list.length; i++)
                        emit_movups_x_rbp (callee_xmm_list[i], -(frame_bytes + 16 * (i + 1)));
                    if (total_sub > 0)
                        emitter.add_rsp (total_sub);
                    if (!omit_frame)
                        emitter.pop_rbp ();
                    emitter.jmp_rel32 (tail_targets[ti]);
                }
            }
            symbols.add (new Symbol (f.name, start, emitter.here () - start));
        }

        public static bool try_compile_function (Emitter emitter, Program program, Function f,
                                                 GenericArray<Symbol> symbols,
                                                 bool bounds_check, bool check_overflow,
                                                 bool program_uses_heap, Label bounds_panic_label,
                                                 bool abi_stable_classes,
                                                 GenericArray<string> weak_used_classes,
                                                 Label null_panic_label,
                                                 bool warn_unused,
                                                 GenericArray<string> global_names,
                                                 GenericArray<ValaType> global_types,
                                                 GenericArray<string> global_type_names,
                                                 GenericArray<int> global_offsets,
                                                 GenericArray<PatchSpace> global_spaces,
                                                 out bool used_write_str, out bool used_write_int,
                                                 out bool used_bounds_panic, out bool used_null_panic) {
            used_write_str = false;
            used_write_int = false;
            used_bounds_panic = false;
            used_null_panic = false;
            if (check_overflow || f.is_async || f.is_asm_body || f.is_ctor || f.is_dtor
                || f.is_compact_free || f.from_lambda != null || f.can_throw || f.is_varargs)
                return false;
            if (f.owner_class != "") {
                unowned var ocd = program.find_class (f.owner_class);
                if (ocd == null || ocd.is_compact)
                    return false;
            }
            if (f.params.length > 6 || f.body == null)
                return false;
            // Returning an array or class hands its reference to the caller, and
            // the epilogue of this backend releases every owned array/class local.
            if (f.return_type == ValaType.ARRAY || f.return_type == ValaType.CLASS)
                return false;
            if (f.return_type != ValaType.VOID && !is_supported_type (program, f.return_type, f.return_type_name))
                return false;
            for (int i = 0; i < f.params.length; i++) {
                var p = f.params[i];
                if (p.is_ref || p.is_out || !is_supported_type (program, p.param_type, p.type_name))
                    return false;
            }

            var ra = new PuzzleRA (emitter, program, bounds_check, program_uses_heap, bounds_panic_label,
                                   abi_stable_classes, weak_used_classes, null_panic_label,
                                   global_names, global_types, global_type_names,
                                   global_offsets, global_spaces);
            ra.cur_fn_name = f.name;
            ra.cur_fn_file = f.file;
            ra.cur_fn = f;
            ra.cur_warn_unused = warn_unused;
            ra.cur_owner_class = f.owner_class;
            ra.cur_nparams = f.params.length;
            for (int i = 0; i < f.params.length; i++) {
                var p = f.params[i];
                ra.var_names.add (p.name);
                ra.var_vregs.add (i);
                ra.var_types.add (p.param_type);
                ra.var_tnames.add (p.type_name);
            }
            for (int i = 0; i < f.requires_exprs.length; i++) {
                if (!ra.check_expr_supported (f.requires_exprs[i]))
                    return false;
            }
            for (int i = 0; i < f.body.length; i++) {
                if (!ra.check_stmt_supported (f.body[i]))
                    return false;
            }
            // Check IndexAssign ops are =, +=, -=
            // (Already safe, but let's reset var_names to params and lower!)
            ra.var_names.length = f.params.length;
            ra.var_vregs.length = f.params.length;
            ra.var_types.length = f.params.length;
            ra.var_tnames.length = f.params.length;
            for (int i = 0; i < f.params.length; i++) {
                var p = f.params[i];
                bool p_u32 = (p.param_type == ValaType.INT) && (p.type_name == "uint32" || p.type_name == "uint");
                bool p_fp = (p.param_type == ValaType.FLOAT || p.param_type == ValaType.DOUBLE);
                bool p_f32 = (p.param_type == ValaType.FLOAT);
                int v = ra.new_vreg (p.param_type == ValaType.ARRAY, is_unsigned_name (p.type_name), p_u32, p_fp, p_f32);
                ra.var_vregs[i] = v;
                ra.push_var_meta (f.line, f.column, true);
                if (p.param_type == ValaType.ARRAY) {
                    ra.set_elem_kind (v, ElemLayout.kind (p.type_name));
                    ra.vreg_arr_fp[v] = arr_fp_of_name (p.type_name);
                }
            }
            bool has_assoc_tre = false;
            if (f.return_type == ValaType.INT) {
                for (int i = 0; i < f.body.length; i++) {
                    if (ra.stmt_has_assoc_tre (f.body[i])) {
                        has_assoc_tre = true;
                        break;
                    }
                }
            }
            ra.cur_bb = ra.new_bb ();
            if (has_assoc_tre) {
                ra.tre_acc_vreg = ra.new_vreg ();
                ra.emit_ir (new IRInst () { op = IROp.MOV_IMM, dst = ra.tre_acc_vreg, imm = 0 });
            }
            if (f.requires_exprs.length > 0) {
                var body_mod = new GenericArray<string> ();
                bool body_mod_ok = true;
                for (int i = 0; i < f.body.length; i++) {
                    if (!Effects.collect_stmt (f.body[i], body_mod, false)) {
                        body_mod_ok = false;
                        break;
                    }
                }
                for (int i = 0; i < f.requires_exprs.length; i++) {
                    var req = f.requires_exprs[i];
                    if (bounds_check) {
                        int bb_fail = ra.new_bb ();
                        int bb_ok = ra.new_bb ();
                        ra.lower_cond_jump_false (req, bb_fail, bb_ok);
                        ra.cur_bb = bb_fail;
                        ra.emit_ir (new IRInst () { op = IROp.BOUNDS_PANIC });
                        ra.cur_bb = bb_ok;
                    }
                    if (body_mod_ok)
                        ra.bce_try_push_requires (req, body_mod);
                }
            }
            ra.tre_loop_bb = ra.new_bb ();
            if (ra.cur_bb + 1 != ra.tre_loop_bb)
                ra.emit_ir (new IRInst () { op = IROp.JMP, target_bb = ra.tre_loop_bb });
            ra.blocks[ra.cur_bb].succs.add (ra.tre_loop_bb);
            ra.cur_bb = ra.tre_loop_bb;
            for (int i = 0; i < f.body.length; i++)
                ra.lower_stmt (f.body[i]);
            ra.pop_vars_lower (f.params.length);
            if (!ra.bb_ends_with_term (ra.cur_bb))
                ra.emit_ir (new IRInst () { op = IROp.RET_VOID });

            if (ra.unsupported_layout)
                return false;
            ra.promote_stack_arrays (f.params.length);
            ra.optimize_loop_fields ();
            ra.solve_puzzles (f.params.length);
            ra.emit_machine_code (f, symbols);
            used_write_str = ra.used_write_str;
            used_write_int = ra.used_write_int;
            used_bounds_panic = ra.used_bounds_panic;
            used_null_panic = ra.used_null_panic;
            return true;
        }
    }
}
