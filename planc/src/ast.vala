// AST nodes for the Planc dialect.
//
// Slice 7 adds: `foreach`, `switch`/`case`/`default`, string slicing `s[start:end]`,
// ternary `?:`, null-coalescing `??`, integer width aliases (`uint8`..`uint64`,
// `size_t`, `char`), hex/binary/char literals, `const`, `static`, and `struct`/`enum` methods.

namespace Planc {

    public enum ValaType {
        VOID,
        INT,
        FLOAT,
        DOUBLE,
        BOOL,
        STRING,
        ENUM,
        STRUCT,
        ARRAY,
        CLASS,
        INTERFACE,
        ERROR,
        TYPE_PARAM,
        POINTER,
        NULL;

        public string label () {
            switch (this) {
                case VOID:       return "void";
                case INT:        return "int";
                case FLOAT:      return "float";
                case DOUBLE:     return "double";
                case BOOL:       return "bool";
                case STRING:     return "string";
                case ENUM:       return "enum";
                case STRUCT:     return "struct";
                case ARRAY:      return "array";
                case CLASS:      return "class";
                case INTERFACE:  return "interface";
                case ERROR:      return "Error";
                case TYPE_PARAM: return "type_param";
                case POINTER:    return "pointer";
                case NULL:       return "null";
                default:         return "?";
            }
        }
    }

    // ------------------------------------------------------------------
    // Expressions. Every node carries a position because a semantic error
    // without one is useless (TC-08).
    // ------------------------------------------------------------------

    public abstract class Expr : Object {
        public int line { get; set; }
        public int column { get; set; }
        public int ref_temp_slot { get; set; default = -1; }
        public bool is_out_arg { get; set; default = false; }
    }

    public class IntLiteral : Expr {
        public int64 value { get; set; }
        public bool is_unsigned { get; set; }
        public bool is_long { get; set; }
    }

    public class FloatLiteral : Expr {
        public uint64 bits { get; set; }
        public bool is_float32 { get; set; }
        public string raw_text { get; set; default = ""; }
    }

    public class BoolLiteral : Expr {
        public bool value { get; set; }
    }

    public class StringLiteral : Expr {
        public string value { get; set; }
    }

    public class TemplateExpr : Expr {
        public GenericArray<Expr> parts { get; private set; }

        public TemplateExpr () {
            parts = new GenericArray<Expr> ();
        }
    }

    public class MemberAccessExpr : Expr {
        public Expr target { get; set; }
        public string member { get; set; }
        public int temp_slot { get; set; default = -1; }
        public string target_del_type { get; set; default = ""; }
        public bool is_null_cond { get; set; default = false; }
        public int nc_slot { get; set; default = -1; }
        public bool skip_visibility_check { get; set; default = false; }
    }

    public class IndexExpr : Expr {
        public Expr target { get; set; }
        public Expr index { get; set; }
        public int temp_slot { get; set; default = -1; }
    }

    public class AddrOfExpr : Expr {
        public Expr target { get; set; }
        public int temp_slot { get; set; default = -1; }
    }

    public class DerefExpr : Expr {
        public Expr target { get; set; }
        public int temp_slot { get; set; default = -1; }
    }

    public class ArrayNewExpr : Expr {
        public ValaType elem_type { get; set; }
        public string elem_type_name { get; set; default = ""; }
        public Expr length_expr { get; set; }
        public Expr? fill_expr { get; set; default = null; }
        public int fill_arr_slot { get; set; default = -1; }
        public int fill_val_slot { get; set; default = -1; }
        public int fill_idx_slot { get; set; default = -1; }
    }

    // `new T[rows, cols]`, lowered to a jagged array of rows. Each row is an
    // independent `T[]`, so every dimension keeps its own bounds check and no
    // index multiplication can overflow.
    public class ArrayNew2Expr : Expr {
        public ValaType elem_type { get; set; }
        public string elem_type_name { get; set; default = ""; }
        public Expr dim0 { get; set; }
        public Expr dim1 { get; set; }
        public int slot_dim0 { get; set; default = -1; }
        public int slot_dim1 { get; set; default = -1; }
        public int slot_outer { get; set; default = -1; }
        public int slot_idx { get; set; default = -1; }
        public int slot_inner { get; set; default = -1; }
    }

    // `a.length[d]` on a 2-dimensional array.
    public class LengthDimExpr : Expr {
        public Expr target { get; set; }
        public Expr dim { get; set; }
    }

    public class ArrayLiteralExpr : Expr {
        public GenericArray<Expr> elements { get; private set; }
        public ValaType elem_type { get; set; default = ValaType.INT; }
        public string elem_type_name { get; set; default = ""; }
        public bool is_varargs_pack { get; set; default = false; }

        public ArrayLiteralExpr () {
            elements = new GenericArray<Expr> ();
        }
    }

    public class StructLiteral : Expr {
        public string struct_name { get; set; }
        public GenericArray<string> field_names { get; private set; }
        public GenericArray<Expr> field_values { get; private set; }
        public int temp_slot { get; set; default = -1; }

        public StructLiteral () {
            field_names = new GenericArray<string> ();
            field_values = new GenericArray<Expr> ();
        }
    }

    public class TupleExpr : Expr {
        public GenericArray<Expr> elements { get; private set; }
        public int temp_slot { get; set; default = -1; }

        public TupleExpr () {
            elements = new GenericArray<Expr> ();
        }
    }

    public class VarRef : Expr {
        public string name { get; set; }
        public int temp_slot { get; set; default = -1; }
        public string target_del_type { get; set; default = ""; }
    }

    public class UnaryExpr : Expr {
        public string op { get; set; }      // - ! ~
        public Expr operand { get; set; }
    }

    public class BinaryExpr : Expr {
        public string op { get; set; }      // + - * / % << >> & | ^ < > <= >= == != && || in
        public Expr left { get; set; }
        public Expr right { get; set; }
        // `.in` temporaries: needle, array header, index and length slots.
        public int in_needle_slot { get; set; default = -1; }
        public int in_arr_slot { get; set; default = -1; }
        public int in_idx_slot { get; set; default = -1; }
        public int in_len_slot { get; set; default = -1; }
    }

    public class CallExpr : Expr {
        public string callee { get; set; }
        public GenericArray<Expr> args { get; private set; }
        public GenericArray<string> type_arg_names { get; private set; }
        public GenericArray<int> span_slots { get; private set; }
        public int temp_slot { get; set; default = -1; }

        public CallExpr () {
            args = new GenericArray<Expr> ();
            type_arg_names = new GenericArray<string> ();
            span_slots = new GenericArray<int> ();
        }
    }

    public class NullLiteral : Expr {
    }

    // `sizeof (T)` / `sizeof (expr)` and `packed_size (T)` / `packed_size (expr)`.
    public class SizeofExpr : Expr {
        public ValaType target_type { get; set; default = ValaType.VOID; }
        public string type_name { get; set; default = ""; }
        public Expr? operand { get; set; default = null; }
        public bool is_type_form { get; set; default = true; }
        public bool is_packed_size { get; set; default = false; }
    }

    public class VaArgExpr : Expr {
        public Expr target { get; set; }
        public ValaType arg_type { get; set; }
        public string arg_type_name { get; set; default = ""; }
    }

    public class ClassNewExpr : Expr {
        public string class_name { get; set; }
        public string ctor_name { get; set; default = ""; }
        public GenericArray<Expr> args { get; private set; }
        public GenericArray<string> init_names { get; private set; }
        public GenericArray<Expr> init_values { get; private set; }

        public ClassNewExpr () {
            args = new GenericArray<Expr> ();
            init_names = new GenericArray<string> ();
            init_values = new GenericArray<Expr> ();
        }
    }

    public class MethodCallExpr : Expr {
        public Expr? target { get; set; }
        public bool is_base_call { get; set; default = false; }
        public string method_name { get; set; }
        public GenericArray<Expr> args { get; private set; }
        public int temp_slot { get; set; default = -1; }
        // Array builtin temporaries (`resize`/`move`).
        public int bi_slot1 { get; set; default = -1; }
        public int bi_slot2 { get; set; default = -1; }
        public int bi_slot3 { get; set; default = -1; }
        public int bi_slot4 { get; set; default = -1; }
        public int bi_slot5 { get; set; default = -1; }
        public bool skip_visibility_check { get; set; default = false; }
        public int bi_slot6 { get; set; default = -1; }
        public int bi_slot7 { get; set; default = -1; }
        public int bi_slot8 { get; set; default = -1; }
        public int bi_slot9 { get; set; default = -1; }
        public int bi_slot10 { get; set; default = -1; }
        public int bi_slot11 { get; set; default = -1; }
        public int bi_slot12 { get; set; default = -1; }
        public bool is_null_cond { get; set; default = false; }
        public int nc_slot { get; set; default = -1; }
        public GenericArray<int> span_slots { get; private set; }

        public MethodCallExpr () {
            args = new GenericArray<Expr> ();
            span_slots = new GenericArray<int> ();
        }
    }

    public class TypeCheckExpr : Expr {
        public string op { get; set; }   // "is", "as", "cast"
        public Expr operand { get; set; }
        public ValaType target_type { get; set; default = ValaType.CLASS; }
        public string target_type_name { get; set; default = ""; }
        public string bind_name { get; set; default = ""; }
        public int bind_slot { get; set; default = -1; }
    }

    public class SliceExpr : Expr {
        public Expr target { get; set; }
        public Expr start { get; set; }
        public Expr end { get; set; }
    }

    public class TernaryExpr : Expr {
        public Expr condition { get; set; }
        public Expr then_expr { get; set; }
        public Expr else_expr { get; set; }
        public int temp_slot { get; set; default = -1; }
    }

    public class CoalesceExpr : Expr {
        public Expr left { get; set; }
        public Expr right { get; set; }
        public int temp_slot { get; set; default = -1; }
    }

    public class IncDecExpr : Expr {
        public bool is_prefix { get; set; }
        public string op { get; set; }   // "++" or "--"
        public Expr target { get; set; }
    }

    public class YieldExpr : Expr {
        public Expr? value { get; set; default = null; }
    }

    public class LambdaExpr : Expr {
        public GenericArray<string> param_names { get; private set; }
        public GenericArray<Statement> body { get; private set; }
        public Expr? expr_body { get; set; }
        public string delegate_type_name { get; set; default = ""; }
        public string synth_func_name { get; set; default = ""; }
        public int temp_slot { get; set; default = -1; }
        public GenericArray<string> captured_names { get; private set; }
        public GenericArray<ValaType> captured_types { get; private set; }
        public GenericArray<string> captured_type_names { get; private set; }
        public GenericArray<bool> captured_is_box { get; private set; }
        public GenericArray<bool> captured_is_weak { get; private set; }
        public int ref_cap_count { get; set; default = 0; }

        public LambdaExpr () {
            param_names = new GenericArray<string> ();
            body = new GenericArray<Statement> ();
            captured_names = new GenericArray<string> ();
            captured_types = new GenericArray<ValaType> ();
            captured_type_names = new GenericArray<string> ();
            captured_is_box = new GenericArray<bool> ();
            captured_is_weak = new GenericArray<bool> ();
        }
    }

    // ------------------------------------------------------------------
    // Statements.
    // ------------------------------------------------------------------

    public abstract class Statement : Object {
        public int line { get; set; }
        public int column { get; set; }
    }

    public class PrintStatement : Statement {
        public Expr value { get; set; }
    }

    public class ExitStatement : Statement {
        public Expr value { get; set; }
    }

    public class ReturnStatement : Statement {
        public Expr? value { get; set; }    // null: bare `return;`
    }

    public class VarDeclStatement : Statement {
        public ValaType decl_type { get; set; default = ValaType.INT; }
        public string decl_type_name { get; set; default = ""; }
        public bool infer_type { get; set; default = false; }
        public bool is_weak { get; set; default = false; }
        public bool is_unowned { get; set; default = false; }
        public bool stack_alloc { get; set; default = false; }
        public bool is_const { get; set; default = false; }
        public bool is_readonly { get; set; default = false; }
        public int fixed_len { get; set; default = -1; }
        public string name { get; set; }
        public Expr? init { get; set; }     // null: zero/empty-initialized
    }

    public class AssignStatement : Statement {
        public string name { get; set; }
        public Expr value { get; set; }
    }

    public class FieldAssignStatement : Statement {
        public Expr target { get; set; }    // VarRef or MemberAccessExpr
        public string field_name { get; set; }
        public string op { get; set; default = "="; }   // = += -=
        public Expr value { get; set; }
    }

    public class IndexAssignStatement : Statement {
        public Expr target { get; set; }
        public Expr index { get; set; }
        public string op { get; set; default = "="; }   // = += -=
        public Expr value { get; set; }
    }

    public class DerefAssignStatement : Statement {
        public Expr target { get; set; }
        public string op { get; set; default = "="; }
        public Expr value { get; set; }
    }

    // An expression evaluated for its effect, usually a call.
    public class ExprStatement : Statement {
        public Expr expr { get; set; }
    }

    public class BlockStatement : Statement {
        public GenericArray<Statement> statements { get; private set; }
        public bool scoped { get; set; default = true; }
        // `swap (a, b)` lowers to a block; these keep the two operands so the
        // type check can require identical types before the stores run.
        public Expr? swap_a { get; set; default = null; }
        public Expr? swap_b { get; set; default = null; }
        public int swap_check_idx { get; set; default = -1; }

        public BlockStatement () {
            statements = new GenericArray<Statement> ();
        }
    }

    public class CtorChainStatement : Statement {
        public bool is_this { get; set; default = false; }
        public string subname { get; set; default = ""; }
        public GenericArray<Expr> args { get; private set; }

        public CtorChainStatement () {
            args = new GenericArray<Expr> ();
        }
    }

    public class IfStatement : Statement {
        public Expr condition { get; set; }
        public Statement then_body { get; set; }
        public Statement? else_body { get; set; }
    }

    public class WhileStatement : Statement {
        public Expr condition { get; set; }
        public Statement body { get; set; }
    }

    public class DoWhileStatement : Statement {
        public Statement body { get; set; }
        public Expr condition { get; set; }
    }

    public class ForStatement : Statement {
        public Statement? init { get; set; }
        public Expr? condition { get; set; }
        public Statement? step { get; set; }
        public Statement body { get; set; }
    }

    public class BreakStatement : Statement {
    }

    public class ContinueStatement : Statement {
    }

    public class LockStatement : Statement {
        public Expr target { get; set; }
        public Statement body { get; set; }
    }

    public class ViewStatement : Statement {
        public ValaType target_type { get; set; default = ValaType.INT; }
        public string target_type_name { get; set; default = ""; }
        public bool target_is_array { get; set; default = false; }
        public string var_name { get; set; default = ""; }
        public Expr source_expr { get; set; }
        public Expr? offset_expr { get; set; default = null; }
        public Statement body { get; set; }
    }

    public class ForeachStatement : Statement {
        public ValaType elem_type { get; set; default = ValaType.INT; }
        public string elem_type_name { get; set; default = ""; }
        public bool is_varargs_pack { get; set; default = false; }
        public bool infer_type { get; set; default = false; }
        public bool is_unowned { get; set; default = false; }
        public bool is_reverse { get; set; default = false; }
        public string var_name { get; set; }
        public Expr collection { get; set; }
        public Statement body { get; set; }
    }

    public class SwitchCase : Object {
        public GenericArray<Expr> values { get; private set; }
        public GenericArray<Statement> body { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public SwitchCase () {
            values = new GenericArray<Expr> ();
            body = new GenericArray<Statement> ();
        }
    }

    public class SwitchStatement : Statement {
        public Expr target { get; set; }
        public GenericArray<SwitchCase> cases { get; private set; }
        public GenericArray<Statement> default_body { get; private set; }
        public bool has_default { get; set; default = false; }

        public SwitchStatement () {
            cases = new GenericArray<SwitchCase> ();
            default_body = new GenericArray<Statement> ();
        }
    }

    // ------------------------------------------------------------------
    // Type declarations, functions and program.
    // ------------------------------------------------------------------

    public class EnumMember : Object {
        public string name { get; set; }
        public int64 value { get; set; }
    }

    public class EnumDecl : Object {
        public string name { get; set; }
        public string file { get; set; default = ""; }
        public bool is_defined { get; set; default = false; }
        public GenericArray<EnumMember> members { get; private set; }
        public GenericArray<Function> methods { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public EnumDecl () {
            members = new GenericArray<EnumMember> ();
            methods = new GenericArray<Function> ();
        }

        public unowned EnumMember? find_member (string mname) {
            foreach (unowned var m in members) {
                if (m.name == mname)
                    return m;
            }
            return null;
        }

        public unowned Function? find_method (string mname) {
            foreach (unowned var m in methods) {
                if (m.name == mname || m.method_name == mname)
                    return m;
            }
            return null;
        }
    }

    public class StructField : Object {
        public ValaType field_type { get; set; }
        public string type_name { get; set; default = ""; }
        public bool is_weak { get; set; default = false; }
        public bool is_unowned { get; set; default = false; }
        public bool stack_alloc { get; set; default = false; }
        public bool is_const { get; set; default = false; }
        public bool is_readonly { get; set; default = false; }
        public int fixed_len { get; set; default = -1; }
        public string name { get; set; }
        public int line { get; set; }
        public int column { get; set; }
    }

    public class StructDecl : Object {
        public string name { get; set; }
        public string file { get; set; default = ""; }
        public bool is_defined { get; set; default = false; }
        public bool is_union { get; set; default = false; }
        public bool is_packed { get; set; default = false; }
        public bool is_simple_type { get; set; default = false; }
        public bool is_generic_template { get; set; default = false; }
        public bool is_delegate { get; set; default = false; }
        public GenericArray<string> type_params { get; private set; }
        public GenericArray<StructField> fields { get; private set; }
        public GenericArray<Function> methods { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public StructDecl () {
            type_params = new GenericArray<string> ();
            fields = new GenericArray<StructField> ();
            methods = new GenericArray<Function> ();
        }

        public unowned StructField? find_field (string fname) {
            foreach (unowned var f in fields) {
                if (f.name == fname)
                    return f;
            }
            return null;
        }

        public unowned Function? find_method (string mname) {
            foreach (unowned var m in methods) {
                if (m.name == mname || m.method_name == mname)
                    return m;
            }
            return null;
        }
    }

    public class Param : Object {
        public ValaType param_type { get; set; }
        public string type_name { get; set; default = ""; }
        public bool is_weak { get; set; default = false; }
        public bool is_unowned { get; set; default = false; }
        public bool stack_alloc { get; set; default = false; }
        public bool is_const { get; set; default = false; }
        public bool is_readonly { get; set; default = false; }
        public int fixed_len { get; set; default = -1; }
        public string name { get; set; }
        public bool unmanaged { get; set; default = false; }
        public bool is_ref { get; set; default = false; }
        public bool is_out { get; set; default = false; }
        public bool is_in { get; set; default = false; }
        public bool is_span { get; set; default = false; }
        public Expr? default_value { get; set; default = null; }
        public int line { get; set; }
        public int column { get; set; }
    }

    public enum Visibility { PUBLIC, PRIVATE, PROTECTED, INTERNAL }

    public class Function : Object {
        public string name { get; set; }
        public Visibility visibility { get; set; default = Visibility.PUBLIC; }
        public bool from_plan { get; set; default = false; }
        public string file { get; set; default = ""; }
        public bool is_compact_free { get; set; default = false; }
        public bool is_arena { get; set; default = false; }
        public bool is_noalloc { get; set; default = false; }
        public bool is_always_inline { get; set; default = false; }
        public bool is_checked_overflow { get; set; default = false; }
        public bool is_wrap { get; set; default = false; }
        public bool is_varargs { get; set; default = false; }
        public GenericArray<string> type_params { get; private set; }
        public bool is_generic_template { get; set; default = false; }
        public string method_name { get; set; default = ""; }
        public ValaType return_type { get; set; default = ValaType.VOID; }
        public string return_type_name { get; set; default = ""; }
        public bool return_unowned { get; set; default = false; }
        public bool is_void {
            get { return return_type == ValaType.VOID; }
        }
        public bool is_virtual { get; set; default = false; }
        public bool is_override { get; set; default = false; }
        public bool is_abstract { get; set; default = false; }
        public bool is_static { get; set; default = false; }
        public bool is_ctor { get; set; default = false; }
        public string ctor_subname { get; set; default = ""; }
        public bool is_dtor { get; set; default = false; }
        public bool has_base_call { get; set; default = false; }
        public bool has_this_call { get; set; default = false; }
        public string this_ctor_subname { get; set; default = ""; }
        public GenericArray<Expr> base_args { get; private set; }
        public string owner_class { get; set; default = ""; }
        public string access_class { get; set; default = ""; }
        public int vtable_slot { get; set; default = -1; }
        public int64 iface_id { get; set; default = -1; }
        public int iface_slot { get; set; default = -1; }
        public bool has_body { get; set; default = true; }
        public bool is_async { get; set; default = false; }
        public bool is_asm_body { get; set; default = false; }
        public string asm_body { get; set; default = ""; }
        public int asm_line { get; set; default = 0; }
        public int asm_column { get; set; default = 0; }
        public LambdaExpr? from_lambda { get; set; default = null; }
        public bool is_bang_err { get; set; default = false; }
        public GenericArray<string> throws_domains { get; private set; }
        public bool can_throw {
            get { return throws_domains.length > 0 || is_bang_err; }
        }
        public GenericArray<Param> params { get; private set; }
        public GenericArray<Expr> requires_exprs { get; private set; }
        public GenericArray<Expr> ensures_exprs { get; private set; }
        public GenericArray<Statement> body { get; private set; }
        // Locals the body reads, recorded before the optimizer runs. Folding a
        // constant, inlining a default method body or deleting a loop whose
        // condition became provably false all remove reads from the AST; the
        // unused-variable check runs on the optimized AST, so it consults this
        // list to keep reporting only variables the source never read.
        public GenericArray<string> source_reads { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public Function () {
            params = new GenericArray<Param> ();
            requires_exprs = new GenericArray<Expr> ();
            ensures_exprs = new GenericArray<Expr> ();
            body = new GenericArray<Statement> ();
            base_args = new GenericArray<Expr> ();
            throws_domains = new GenericArray<string> ();
            type_params = new GenericArray<string> ();
            source_reads = new GenericArray<string> ();
        }
    }

    public class SignalDecl : Object {
        public string name { get; set; }
        public ValaType return_type { get; set; default = ValaType.VOID; }
        public string return_type_name { get; set; default = ""; }
        public bool return_unowned { get; set; default = false; }
        public GenericArray<Param> params { get; private set; }
        public bool is_virtual { get; set; default = false; }
        public Function? default_handler { get; set; default = null; }
        public string handler_delegate_name { get; set; default = ""; }
        public int slot_index { get; set; default = -1; }
        // Set when the signal is declared on an interface: `iface_slot` is the
        // position of its slot accessor in the interface method table.
        public string iface_name { get; set; default = ""; }
        public int64 iface_id { get; set; default = -1; }
        public int iface_slot { get; set; default = -1; }
        public int line { get; set; }
        public int column { get; set; }

        public SignalDecl () {
            params = new GenericArray<Param> ();
        }
    }

    public class ClassField : Object {
        public ValaType field_type { get; set; }
        public Visibility visibility { get; set; default = Visibility.PUBLIC; }
        public bool from_plan { get; set; default = false; }
        public string type_name { get; set; default = ""; }
        public bool is_weak { get; set; default = false; }
        public bool is_unowned { get; set; default = false; }
        public bool is_static { get; set; default = false; }
        public bool is_readonly { get; set; default = false; }
        public int fixed_len { get; set; default = -1; }
        public string name { get; set; }
        public Expr? init { get; set; }
        public int line { get; set; }
        public int column { get; set; }
    }

    public class ClassDecl : Object {
        public string name { get; set; }
        public string file { get; set; default = ""; }
        public string base_name { get; set; default = ""; }
        public bool is_abstract { get; set; default = false; }
        public bool is_sealed { get; set; default = false; }
        public bool is_compact { get; set; default = false; }
        public bool is_defined { get; set; default = false; }
        public bool is_union { get; set; default = false; }
        public bool is_packed { get; set; default = false; }
        public bool is_simple_type { get; set; default = false; }
        public bool is_generic_template { get; set; default = false; }
        public GenericArray<string> type_params { get; private set; }
        public GenericArray<string> iface_names { get; private set; }
        public GenericArray<ClassField> fields { get; private set; }
        public GenericArray<Function> methods { get; private set; }
        public GenericArray<SignalDecl> signals { get; private set; }
        public GenericArray<Function> named_ctors { get; private set; }
        public Function? ctor { get; set; }
        public Function? dtor { get; set; }
        public int vtable_rodata_offset { get; set; default = -1; }
        public int itable_rodata_offset { get; set; default = -1; }
        public bool needs_finalizer { get; set; default = false; }
        public bool has_trivial_init { get; set; default = false; }
        public GenericArray<string> vtable_method_names { get; private set; }
        public GenericArray<string> vtable_impl_symbols { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public ClassDecl () {
            type_params = new GenericArray<string> ();
            iface_names = new GenericArray<string> ();
            fields = new GenericArray<ClassField> ();
            methods = new GenericArray<Function> ();
            signals = new GenericArray<SignalDecl> ();
            named_ctors = new GenericArray<Function> ();
            vtable_method_names = new GenericArray<string> ();
            vtable_impl_symbols = new GenericArray<string> ();
        }

        public unowned Function? find_own_named_ctor (string sub) {
            foreach (unowned var c in named_ctors) {
                if (c.ctor_subname == sub)
                    return c;
            }
            return null;
        }

        public unowned ClassField? find_own_field (string fname) {
            foreach (unowned var f in fields) {
                if (f.name == fname)
                    return f;
            }
            return null;
        }

        public unowned SignalDecl? find_own_signal (string sname) {
            foreach (unowned var s in signals) {
                if (s.name == sname)
                    return s;
            }
            return null;
        }

        public unowned Function? find_own_method (string mname) {
            foreach (unowned var m in methods) {
                if (m.name == mname || m.method_name == mname)
                    return m;
            }
            return null;
        }
    }

    public class ConstDecl : Object {
        public ValaType const_type { get; set; default = ValaType.INT; }
        public string file { get; set; default = ""; }
        public string type_name { get; set; default = ""; }
        public bool is_weak { get; set; default = false; }
        public bool is_unowned { get; set; default = false; }
        public bool stack_alloc { get; set; default = false; }
        public bool is_const { get; set; default = false; }
        public bool is_readonly { get; set; default = false; }
        public int fixed_len { get; set; default = -1; }
        public string name { get; set; }
        public string owner_type { get; set; default = ""; }
        public int64 int_value { get; set; }
        public string str_value { get; set; default = ""; }
        public Expr? init_expr { get; set; default = null; }
        public int rodata_offset { get; set; default = -1; }
        public int line { get; set; }
        public int column { get; set; }
    }

    public class DeferStatement : Statement {
        public bool is_errdefer { get; set; default = false; }
        public Statement body { get; set; }
    }

    public class ThrowStatement : Statement {
        public bool is_light_code { get; set; default = false; }
        public string domain_name { get; set; default = ""; }
        public string code_name { get; set; default = ""; }
        public Expr message { get; set; }
    }

    public class CatchClause : Object {
        public string domain_name { get; set; }
        public string var_name { get; set; }
        public GenericArray<Statement> body { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public CatchClause () {
            body = new GenericArray<Statement> ();
        }
    }

    public class TryStatement : Statement {
        public GenericArray<Statement> try_body { get; private set; }
        public GenericArray<CatchClause> catches { get; private set; }
        public GenericArray<Statement> finally_body { get; private set; }
        public bool has_finally { get; set; default = false; }

        public TryStatement () {
            try_body = new GenericArray<Statement> ();
            catches = new GenericArray<CatchClause> ();
            finally_body = new GenericArray<Statement> ();
        }
    }

    public class ErrorDomainDecl : Object {
        public string name { get; set; }
        public int domain_id { get; set; }
        public bool is_defined { get; set; default = false; }
        public GenericArray<EnumMember> codes { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public ErrorDomainDecl () {
            codes = new GenericArray<EnumMember> ();
        }

        public unowned EnumMember? find_code (string cname) {
            foreach (unowned var m in codes) {
                if (m.name == cname)
                    return m;
            }
            return null;
        }
    }

    public class InterfaceDecl : Object {
        public string name { get; set; }
        public int64 iface_id { get; set; }
        public bool is_defined { get; set; default = false; }

        public static int64 compute_iface_id (string name) {
            uint64 h = 14695981039346656037ULL;
            for (int i = 0; i < name.length; i++) {
                h ^= (uint64) (uint8) name[i];
                h *= 1099511628211ULL;
            }
            int64 res = (int64) (h & 0x7FFFFFFFFFFFFFFFULL);
            return (res == 0) ? 1 : res;
        }
        public bool is_generic_template { get; set; default = false; }
        public GenericArray<string> type_params { get; private set; }
        public GenericArray<string> prereq_names { get; private set; }
        public GenericArray<Function> methods { get; private set; }
        public GenericArray<SignalDecl> signals { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public InterfaceDecl () {
            type_params = new GenericArray<string> ();
            prereq_names = new GenericArray<string> ();
            methods = new GenericArray<Function> ();
            signals = new GenericArray<SignalDecl> ();
        }

        public unowned SignalDecl? find_own_signal (string sname) {
            foreach (unowned var s in signals) {
                if (s.name == sname)
                    return s;
            }
            return null;
        }

        public unowned Function? find_own_method (string mname) {
            foreach (unowned var m in methods) {
                if (m.name == mname || m.method_name == mname)
                    return m;
            }
            return null;
        }
    }

    public class DelegateDecl : Object {
        public string name { get; set; }
        public bool is_defined { get; set; default = false; }
        public bool is_generic_template { get; set; default = false; }
        public GenericArray<string> type_params { get; private set; }
        public ValaType return_type { get; set; default = ValaType.VOID; }
        public string return_type_name { get; set; default = ""; }
        public bool return_unowned { get; set; default = false; }
        public GenericArray<Param> params { get; private set; }
        public GenericArray<string> throws_domains { get; private set; }
        public int line { get; set; }
        public int column { get; set; }

        public DelegateDecl () {
            type_params = new GenericArray<string> ();
            params = new GenericArray<Param> ();
            throws_domains = new GenericArray<string> ();
        }
    }

    public class GenericInstantiation : Object {
        public string template_name { get; set; }
        public string mangled_name { get; set; }
        public bool is_struct { get; set; default = false; }
        public bool is_interface { get; set; default = false; }
        public bool is_delegate { get; set; default = false; }
        public bool has_type_param { get; set; default = false; }
        public GenericArray<ValaType> arg_types { get; private set; }
        public GenericArray<string> arg_type_names { get; private set; }

        public GenericInstantiation () {
            arg_types = new GenericArray<ValaType> ();
            arg_type_names = new GenericArray<string> ();
        }
    }

    public sealed class StrIndexMap : Object {
        private string[] keys;
        private int[] vals;
        private int count = 0;
        private int cap = 0;

        public StrIndexMap () {
            init_cap (32);
        }

        private void init_cap (int ncap) {
            cap = ncap;
            keys = new string[cap];
            vals = new int[cap];
            for (int i = 0; i < cap; i++) {
                keys[i] = "";
                vals[i] = -1;
            }
            count = 0;
        }

        private static int hash_str (string s) {
            uint32 h = 216613626u;
            for (int i = 0; i < s.length; i++) {
                h = h ^ (uint32) s[i];
                h = h * 16777619u;
            }
            return (int) (h & 0x7FFFFFFFu);
        }

        private void rehash (int ncap) {
            string[] ok = keys;
            int[] ov = vals;
            int ocap = cap;
            init_cap (ncap);
            int mask = cap - 1;
            for (int i = 0; i < ocap; i++) {
                if (ov[i] >= 0) {
                    int idx = hash_str (ok[i]) & mask;
                    while (vals[idx] >= 0)
                        idx = (idx + 1) & mask;
                    keys[idx] = ok[i];
                    vals[idx] = ov[i];
                    count++;
                }
            }
        }

        public void put (string key, int val) {
            if ((count + 1) * 10 >= cap * 7)
                rehash (cap << 1);
            int mask = cap - 1;
            int idx = hash_str (key) & mask;
            while (vals[idx] >= 0) {
                if (keys[idx] == key) {
                    vals[idx] = val;
                    return;
                }
                idx = (idx + 1) & mask;
            }
            keys[idx] = key;
            vals[idx] = val;
            count++;
        }

        public int lookup (string key) {
            int mask = cap - 1;
            int idx = hash_str (key) & mask;
            while (vals[idx] >= 0) {
                if (keys[idx] == key)
                    return vals[idx];
                idx = (idx + 1) & mask;
            }
            return -1;
        }
    }

    public class TypeLayout : Object {
        public int slots;
        public int storage_bytes;
        public int packed_bytes;
        public int[] field_bytes;
        public int[] field_byte_offsets;
        public int[] field_slot_offsets;
        public bool has_refs;
        public bool is_pod;
    }

    public sealed class Program : Object {
        private StrIndexMap fn_idx = new StrIndexMap ();
        private int fn_idx_len = 0;
        private StrIndexMap enum_idx = new StrIndexMap ();
        private int enum_idx_len = 0;
        private StrIndexMap struct_idx = new StrIndexMap ();
        private int struct_idx_len = 0;
        private StrIndexMap class_idx = new StrIndexMap ();
        private int class_idx_len = 0;
        private StrIndexMap iface_idx = new StrIndexMap ();
        private int iface_idx_len = 0;
        private StrIndexMap inst_idx = new StrIndexMap ();
        private int inst_idx_len = 0;
        private StrIndexMap del_idx = new StrIndexMap ();
        private int del_idx_len = 0;
        private StrIndexMap err_idx = new StrIndexMap ();
        private int err_idx_len = 0;
        private StrIndexMap const_idx = new StrIndexMap ();
        private int const_idx_len = 0;
        private StrIndexMap ns_idx = new StrIndexMap ();
        private int ns_idx_len = 0;
        public GenericArray<Function> functions { get; private set; }
        public GenericArray<GlobalVar> globals { get; private set; }
        public GenericArray<ConstDecl> consts { get; private set; }
        public GenericArray<EnumDecl> enums { get; private set; }
        public GenericArray<StructDecl> structs { get; private set; }
        public GenericArray<ClassDecl> classes { get; private set; }
        public GenericArray<ErrorDomainDecl> error_domains { get; private set; }
        public GenericArray<InterfaceDecl> interfaces { get; private set; }
        public GenericArray<DelegateDecl> delegates { get; private set; }
        public GenericArray<GenericInstantiation> instantiations { get; private set; }
        // True when the source used a tuple literal. Codegen synthesizes the
        // tuple's struct on first use, so a program that has one cannot be
        // lowered by the parallel code generator.
        public bool saw_tuple { get; set; default = false; }
        private int monomorphized_cursor = 0;
        private const int MAX_GENERIC_INSTANTIATIONS = 4096;

        public Program () {
            functions = new GenericArray<Function> ();
            globals = new GenericArray<GlobalVar> ();
            consts = new GenericArray<ConstDecl> ();
            enums = new GenericArray<EnumDecl> ();
            structs = new GenericArray<StructDecl> ();
            classes = new GenericArray<ClassDecl> ();
            error_domains = new GenericArray<ErrorDomainDecl> ();
            interfaces = new GenericArray<InterfaceDecl> ();
            delegates = new GenericArray<DelegateDecl> ();
            instantiations = new GenericArray<GenericInstantiation> ();
            // Every class derives from Object unless it says otherwise, so the
            // root exists before parsing: `Object o = x;` must type-check.
            var root = new ClassDecl () { name = "Object", is_defined = true };
            classes.add (root);
        }

        public unowned ErrorDomainDecl? find_error_domain (string name) {
            while (err_idx_len < error_domains.length) {
                err_idx.put (error_domains[err_idx_len].name, err_idx_len);
                err_idx_len++;
            }
            int i = err_idx.lookup (name);
            return (i >= 0) ? error_domains[i] : null;
        }

        public unowned InterfaceDecl? find_interface (string name) {
            while (iface_idx_len < interfaces.length) {
                iface_idx.put (interfaces[iface_idx_len].name, iface_idx_len);
                iface_idx_len++;
            }
            int i = iface_idx.lookup (name);
            return (i >= 0) ? interfaces[i] : null;
        }

        public unowned DelegateDecl? find_delegate (string name) {
            while (del_idx_len < delegates.length) {
                del_idx.put (delegates[del_idx_len].name, del_idx_len);
                del_idx_len++;
            }
            var key = name.has_suffix ("?") ? name.substring (0, name.length - 1) : name;
            int i = del_idx.lookup (key);
            return (i >= 0) ? delegates[i] : null;
        }

        public void register_delegate_struct (string name) {
            if (find_struct (name) != null)
                return;
            var sd = new StructDecl () {
                name = name,
                is_defined = true,
                is_delegate = true
            };
            sd.fields.add (new StructField () {
                field_type = ValaType.INT,
                type_name = "",
                name = "#code"
            });
            sd.fields.add (new StructField () {
                field_type = ValaType.STRING,
                type_name = "string?",
                name = "#env"
            });
            structs.add (sd);
        }

        public unowned ConstDecl? find_const (string owner, string cname) {
            while (const_idx_len < consts.length) {
                var c = consts[const_idx_len];
                const_idx.put (@"$(c.owner_type)::$(c.name)", const_idx_len);
                const_idx_len++;
            }
            int i = const_idx.lookup (@"$owner::$cname");
            return (i >= 0) ? consts[i] : null;
        }

        public unowned Function? find (string name) {
            while (fn_idx_len < functions.length) {
                fn_idx.put (functions[fn_idx_len].name, fn_idx_len);
                fn_idx_len++;
            }
            int i = fn_idx.lookup (name);
            return (i >= 0) ? functions[i] : null;
        }

        public unowned EnumDecl? find_enum (string name) {
            while (enum_idx_len < enums.length) {
                enum_idx.put (enums[enum_idx_len].name, enum_idx_len);
                enum_idx_len++;
            }
            int i = enum_idx.lookup (name);
            return (i >= 0) ? enums[i] : null;
        }

        public unowned StructDecl? find_struct (string name) {
            while (struct_idx_len < structs.length) {
                struct_idx.put (structs[struct_idx_len].name, struct_idx_len);
                struct_idx_len++;
            }
            var key = name.has_suffix ("?") ? name.substring (0, name.length - 1) : name;
            int i = struct_idx.lookup (key);
            return (i >= 0) ? structs[i] : null;
        }

        public static bool is_ref_type (ValaType t) {
            return t == ValaType.STRING || t == ValaType.ARRAY
                || t == ValaType.CLASS || t == ValaType.INTERFACE || t == ValaType.ERROR
                || t == ValaType.POINTER;
        }

        public TypeLayout type_layout (ValaType t, string tname) {
            var tl = new TypeLayout ();
            if (t == ValaType.VOID) {
                tl.slots = 0;
                tl.storage_bytes = 0;
                tl.packed_bytes = 0;
                tl.field_bytes = new int[0];
                tl.field_byte_offsets = new int[0];
                tl.field_slot_offsets = new int[0];
                tl.has_refs = false;
                tl.is_pod = false;
                return tl;
            }
            if (t == ValaType.STRUCT) {
                unowned var sd = find_struct (tname);
                if (sd == null) {
                    var key = tname.has_suffix ("?") ? tname.substring (0, tname.length - 1) : tname;
                    bool is_del = (find_delegate (key) != null);
                    tl.slots = 1;
                    tl.storage_bytes = 8;
                    tl.packed_bytes = 8;
                    tl.field_bytes = new int[0];
                    tl.field_byte_offsets = new int[0];
                    tl.field_slot_offsets = new int[0];
                    tl.has_refs = is_del;
                    tl.is_pod = !is_del;
                    return tl;
                }
                int nf = sd.fields.length;
                tl.field_bytes = new int[nf];
                tl.field_byte_offsets = new int[nf];
                tl.field_slot_offsets = new int[nf];
                int slot_off = 0;
                int max_slots = 0;
                int byte_off = 0;
                int max_bytes = 0;
                bool refs = false;
                bool pod = true;
                for (int i = 0; i < nf; i++) {
                    var fld = sd.fields[i];
                    if (fld.fixed_len > 0) {
                        string etn = fld.type_name.has_suffix ("[]")
                            ? fld.type_name.substring (0, fld.type_name.length - 2)
                            : fld.type_name;
                        int eb = packed_field_bytes (ValaType.INT, etn);
                        if (etn == "float") eb = 4;
                        else if (etn == "double" || etn == "string" || etn == "bool" || etn == "int" || etn == "int64" || etn == "uint64") eb = 8;
                        int fb_arr = fld.fixed_len * eb;
                        int fs_arr = (fb_arr + 7) / 8;
                        if (fs_arr < 1) fs_arr = 1;
                        tl.field_slot_offsets[i] = sd.is_union ? 0 : slot_off;
                        if (sd.is_union) {
                            if (fs_arr > max_slots) max_slots = fs_arr;
                        } else {
                            slot_off += fs_arr;
                        }
                        int fb = sd.is_packed ? fb_arr : (8 * fs_arr);
                        tl.field_bytes[i] = fb;
                        tl.field_byte_offsets[i] = sd.is_union ? 0 : byte_off;
                        if (sd.is_union) {
                            if (fb > max_bytes) max_bytes = fb;
                        } else {
                            byte_off += fb;
                        }
                        if (etn == "string") {
                            refs = true;
                            pod = false;
                        }
                        continue;
                    }
                    var fl = type_layout (fld.field_type, fld.type_name);
                    tl.field_slot_offsets[i] = sd.is_union ? 0 : slot_off;
                    if (sd.is_union) {
                        if (fl.slots > max_slots)
                            max_slots = fl.slots;
                    } else {
                        slot_off += fl.slots;
                    }
                    int fb = sd.is_packed
                        ? ((fld.field_type == ValaType.STRUCT && find_struct (fld.type_name) != null)
                            ? fl.packed_bytes
                            : packed_field_bytes (fld.field_type, fld.type_name))
                        : fl.storage_bytes;
                    tl.field_bytes[i] = fb;
                    tl.field_byte_offsets[i] = sd.is_union ? 0 : byte_off;
                    if (sd.is_union) {
                        if (fb > max_bytes)
                            max_bytes = fb;
                    } else {
                        byte_off += fb;
                    }
                    if (fl.has_refs)
                        refs = true;
                    if (!fl.is_pod)
                        pod = false;
                }
                tl.packed_bytes = sd.is_packed ? (sd.is_union ? max_bytes : byte_off) : 0;
                if (sd.is_packed) {
                    tl.slots = (tl.packed_bytes > 0) ? (tl.packed_bytes + 7) / 8 : 1;
                } else {
                    tl.slots = sd.is_union ? (max_slots > 0 ? max_slots : 1) : (slot_off > 0 ? slot_off : 1);
                }
                tl.storage_bytes = 8 * tl.slots;
                if (!sd.is_packed)
                    tl.packed_bytes = tl.storage_bytes;
                tl.has_refs = refs;
                tl.is_pod = pod;
                return tl;
            }
            tl.slots = 1;
            tl.storage_bytes = 8;
            tl.packed_bytes = packed_field_bytes (t, tname);
            tl.field_bytes = new int[0];
            tl.field_byte_offsets = new int[0];
            tl.field_slot_offsets = new int[0];
            tl.has_refs = is_ref_type (t);
            tl.is_pod = !tl.has_refs;
            return tl;
        }

        public void verify_type_layouts () {
            foreach (var sd in structs) {
                if (sd.is_generic_template)
                    continue;
                var tl = type_layout (ValaType.STRUCT, sd.name);
                assert (8 * tl.slots == tl.storage_bytes);
                int sum_fb = 0;
                for (int i = 0; i < tl.field_bytes.length; i++) {
                    if (sd.is_union) {
                        if (tl.field_bytes[i] > sum_fb)
                            sum_fb = tl.field_bytes[i];
                    } else {
                        sum_fb += tl.field_bytes[i];
                    }
                }
                assert (tl.storage_bytes >= tl.packed_bytes);
                assert (tl.packed_bytes >= sum_fb);
            }
        }

        public int type_slots (ValaType t, string tname) {
            if (t == ValaType.VOID)
                return 1;
            return type_layout (t, tname).slots;
        }

        // sizeof: every scalar and reference occupies one 8-byte slot in this
        // ABI, and a struct occupies `type_slots` of them.
        public static int packed_field_bytes (ValaType t, string tname) {
            if (t == ValaType.BOOL)
                return 1;
            if (t == ValaType.FLOAT)
                return 4;
            if (t == ValaType.INT) {
                if (tname == "uint8" || tname == "int8" || tname == "char" || tname == "uchar")
                    return 1;
                if (tname == "uint16" || tname == "int16" || tname == "short" || tname == "ushort")
                    return 2;
                if (tname == "uint32" || tname == "int32" || tname == "uint" || tname == "unichar")
                    return 4;
            }
            return 8;
        }

        public int sizeof_bytes (ValaType t, string tname) {
            return type_layout (t, tname).storage_bytes;
        }

        public unowned ClassDecl? find_class (string name) {
            while (class_idx_len < classes.length) {
                class_idx.put (classes[class_idx_len].name, class_idx_len);
                class_idx_len++;
            }
            int i = class_idx.lookup (name);
            return (i >= 0) ? classes[i] : null;
        }

        public void sync_indexes () {
            while (iface_idx_len < interfaces.length) {
                iface_idx.put (interfaces[iface_idx_len].name, iface_idx_len);
                iface_idx_len++;
            }
            while (fn_idx_len < functions.length) {
                fn_idx.put (functions[fn_idx_len].name, fn_idx_len);
                fn_idx_len++;
            }
            while (enum_idx_len < enums.length) {
                enum_idx.put (enums[enum_idx_len].name, enum_idx_len);
                enum_idx_len++;
            }
            while (struct_idx_len < structs.length) {
                struct_idx.put (structs[struct_idx_len].name, struct_idx_len);
                struct_idx_len++;
            }
            while (class_idx_len < classes.length) {
                class_idx.put (classes[class_idx_len].name, class_idx_len);
                class_idx_len++;
            }
            while (inst_idx_len < instantiations.length) {
                inst_idx.put (instantiations[inst_idx_len].mangled_name, inst_idx_len);
                inst_idx_len++;
            }
            while (del_idx_len < delegates.length) {
                del_idx.put (delegates[del_idx_len].name, del_idx_len);
                del_idx_len++;
            }
            while (err_idx_len < error_domains.length) {
                err_idx.put (error_domains[err_idx_len].name, err_idx_len);
                err_idx_len++;
            }
            while (const_idx_len < consts.length) {
                var c = consts[const_idx_len];
                const_idx.put (@"$(c.owner_type)::$(c.name)", const_idx_len);
                const_idx_len++;
            }
            while (ns_idx_len < namespaces.length) {
                ns_idx.put (namespaces[ns_idx_len], ns_idx_len);
                ns_idx_len++;
            }
        }

        public GenericArray<string> namespaces { get; set; default = new GenericArray<string> (); }

        public void register_namespace (string ns) {
            if (ns == "")
                return;
            string acc = "";
            int start = 0;
            for (int i = 0; i <= ns.length; i++) {
                if (i == ns.length || ns[i] == '.') {
                    var part = ns.substring (start, i - start);
                    acc = (acc == "") ? part : @"$acc.$part";
                    if (!has_namespace (acc))
                        namespaces.add (acc);
                    start = i + 1;
                }
            }
        }

        public bool has_namespace (string ns) {
            while (ns_idx_len < namespaces.length) {
                ns_idx.put (namespaces[ns_idx_len], ns_idx_len);
                ns_idx_len++;
            }
            return ns_idx.lookup (ns) >= 0;
        }

        public unowned GenericInstantiation? find_instantiation_by_mangled (string mangled) {
            while (inst_idx_len < instantiations.length) {
                inst_idx.put (instantiations[inst_idx_len].mangled_name, inst_idx_len);
                inst_idx_len++;
            }
            int i = inst_idx.lookup (mangled);
            return (i >= 0) ? instantiations[i] : null;
        }

        private static string sanitize_ident (string s) {
            var sb = new StrBuilder ();
            for (int i = 0; i < s.length; i++) {
                var ch = (char) s[i];
                if (ch == '?')
                    sb.append ("_q");
                else if (ch == '.' || ch == '<' || ch == '>' || ch == ',' || ch == '[' || ch == ']')
                    sb.append_c ('_');
                else
                    sb.append_c (ch);
            }
            return sb.str;
        }

        private static string mangle_type_arg (ValaType t, string tname) {
            if (t == ValaType.ARRAY)
                return "arr_" + sanitize_ident (tname);
            if (t == ValaType.STRING) {
                if (tname == "hstring") return "hstring";
                if (tname == "hstring?") return "hstring_q";
                return (tname == "?" || tname == "string?") ? "string_q" : "string";
            }
            if (t == ValaType.ERROR) {
                if (tname == "" || tname == "Error")
                    return "Error";
                if (tname == "?" || tname == "Error?")
                    return "Error_q";
                return sanitize_ident (tname);
            }
            if (tname != "")
                return sanitize_ident (tname);
            return t.label ();
        }

        private static string strip_q_str (string s) {
            return s.has_suffix ("?") ? s[0:s.length - 1] : s;
        }

        public string request_instantiation (string template_name, bool is_struct,
                                             GenericArray<ValaType> arg_types,
                                             GenericArray<string> arg_type_names,
                                             bool is_interface = false,
                                             bool is_delegate = false) {
            bool has_tp = false;
            for (int i = 0; i < arg_types.length; i++) {
                if (arg_types[i] == ValaType.TYPE_PARAM) {
                    has_tp = true;
                    break;
                }
                var bare = strip_q_str (arg_type_names[i]);
                unowned var sub = (bare != "") ? find_instantiation_by_mangled (bare) : null;
                if (sub != null && sub.has_type_param) {
                    has_tp = true;
                    break;
                }
            }

            if (!has_tp) {
                var sb = new StrBuilder (template_name);
                for (int i = 0; i < arg_types.length; i++) {
                    sb.append ("__");
                    sb.append (mangle_type_arg (arg_types[i], arg_type_names[i]));
                }
                var mangled = sb.str;
                foreach (unowned var existing in instantiations) {
                    if (existing.mangled_name == mangled)
                        return mangled;
                }
                var gi = new GenericInstantiation () {
                    template_name = template_name,
                    mangled_name = mangled,
                    is_struct = is_struct,
                    is_interface = is_interface,
                    is_delegate = is_delegate,
                    has_type_param = false
                };
                for (int i = 0; i < arg_types.length; i++) {
                    gi.arg_types.add (arg_types[i]);
                    gi.arg_type_names.add (arg_type_names[i]);
                }
                instantiations.add (gi);
                return mangled;
            }

            // Parameterized reference inside a generic template: reuse matching key if identical.
            foreach (unowned var existing in instantiations) {
                if (existing.has_type_param && existing.template_name == template_name
                    && existing.is_struct == is_struct
                    && existing.is_interface == is_interface
                    && existing.is_delegate == is_delegate
                    && existing.arg_types.length == arg_types.length) {
                    bool same = true;
                    for (int i = 0; i < arg_types.length; i++) {
                        if (existing.arg_types[i] != arg_types[i]
                            || existing.arg_type_names[i] != arg_type_names[i]) {
                            same = false;
                            break;
                        }
                    }
                    if (same)
                        return existing.mangled_name;
                }
            }
            var tpl_mangled = @"$(template_name)__@tpl_$(instantiations.length)";
            var pgi = new GenericInstantiation () {
                template_name = template_name,
                mangled_name = tpl_mangled,
                is_struct = is_struct,
                is_interface = is_interface,
                is_delegate = is_delegate,
                has_type_param = true
            };
            for (int i = 0; i < arg_types.length; i++) {
                pgi.arg_types.add (arg_types[i]);
                pgi.arg_type_names.add (arg_type_names[i]);
            }
            instantiations.add (pgi);
            return tpl_mangled;
        }

        private void substitute_type (ref ValaType t, ref string tname,
                                      GenericArray<string> tparams,
                                      GenericArray<ValaType> targs,
                                      GenericArray<string> targ_names) {
            if (t == ValaType.TYPE_PARAM) {
                bool is_null = tname.has_suffix ("?");
                var bare = strip_q_str (tname);
                for (int i = 0; i < tparams.length; i++) {
                    if (tparams[i] == bare) {
                        t = targs[i];
                        var rname = targ_names[i];
                        if (is_null && (t == ValaType.STRING || t == ValaType.CLASS
                                        || t == ValaType.INTERFACE || t == ValaType.ERROR)) {
                            if (t == ValaType.STRING)
                                rname = "?";
                            else if (t == ValaType.ERROR && rname == "")
                                rname = "?";
                            else if (!rname.has_suffix ("?"))
                                rname = rname + "?";
                        }
                        tname = rname;
                        return;
                    }
                }
                return;
            }
            if (t == ValaType.ARRAY) {
                bool arr_null = tname.has_suffix ("?");
                var bare = strip_q_str (tname);
                for (int i = 0; i < tparams.length; i++) {
                    if (tparams[i] == bare) {
                        var et = targs[i];
                        var en = targ_names[i];
                        string sname;
                        if (et == ValaType.CLASS || et == ValaType.ENUM
                            || et == ValaType.INTERFACE || et == ValaType.ERROR
                            || et == ValaType.STRUCT
                            || (et == ValaType.INT && en != "")) {
                            sname = (en != "") ? en : et.label ();
                        } else if (et == ValaType.STRING && en.has_suffix ("?")) {
                            sname = "string?";
                        } else {
                            sname = et.label ();
                        }
                        if (arr_null && !sname.has_suffix ("?"))
                            sname = sname + "?";
                        tname = sname;
                        return;
                    }
                }
                unowned var sub = (bare != "") ? find_instantiation_by_mangled (bare) : null;
                if (sub != null && sub.has_type_param) {
                    var ntypes = new GenericArray<ValaType> ();
                    var nnames = new GenericArray<string> ();
                    for (int j = 0; j < sub.arg_types.length; j++) {
                        var at = sub.arg_types[j];
                        var an = sub.arg_type_names[j];
                        substitute_type (ref at, ref an, tparams, targs, targ_names);
                        ntypes.add (at);
                        nnames.add (an);
                    }
                    var rm = request_instantiation (sub.template_name, sub.is_struct, ntypes, nnames, sub.is_interface, sub.is_delegate);
                    tname = arr_null ? (rm + "?") : rm;
                }
                return;
            }
            if ((t == ValaType.CLASS || t == ValaType.STRUCT || t == ValaType.INTERFACE) && tname != "") {
                bool is_null = tname.has_suffix ("?");
                var bare = strip_q_str (tname);
                unowned var sub = find_instantiation_by_mangled (bare);
                if (sub != null && sub.has_type_param) {
                    var ntypes = new GenericArray<ValaType> ();
                    var nnames = new GenericArray<string> ();
                    for (int j = 0; j < sub.arg_types.length; j++) {
                        var at = sub.arg_types[j];
                        var an = sub.arg_type_names[j];
                        substitute_type (ref at, ref an, tparams, targs, targ_names);
                        ntypes.add (at);
                        nnames.add (an);
                    }
                    var rm = request_instantiation (sub.template_name, sub.is_struct, ntypes, nnames, sub.is_interface, sub.is_delegate);
                    tname = is_null ? (rm + "?") : rm;
                }
            }
        }

        public Expr clone_expr_plain (Expr e) {
            return clone_expr (e, new GenericArray<string> (),
                               new GenericArray<ValaType> (),
                               new GenericArray<string> ());
        }

        private Expr clone_expr (Expr e,
                                 GenericArray<string> tparams,
                                 GenericArray<ValaType> targs,
                                 GenericArray<string> targ_names) {
            if (e is IntLiteral) {
                var o = (IntLiteral) e;
                return new IntLiteral () { value = o.value, is_unsigned = o.is_unsigned, is_long = o.is_long, line = o.line, column = o.column };
            }
            if (e is FloatLiteral) {
                var o = (FloatLiteral) e;
                return new FloatLiteral () {
                    bits = o.bits, is_float32 = o.is_float32, raw_text = o.raw_text,
                    line = o.line, column = o.column
                };
            }
            if (e is BoolLiteral) {
                var o = (BoolLiteral) e;
                return new BoolLiteral () { value = o.value, line = o.line, column = o.column };
            }
            if (e is StringLiteral) {
                var o = (StringLiteral) e;
                return new StringLiteral () { value = o.value, line = o.line, column = o.column };
            }
            if (e is NullLiteral) {
                return new NullLiteral () { line = e.line, column = e.column };
            }
            if (e is TemplateExpr) {
                var o = (TemplateExpr) e;
                var n = new TemplateExpr () { line = o.line, column = o.column };
                foreach (var p in o.parts)
                    n.parts.add (clone_expr (p, tparams, targs, targ_names));
                return n;
            }
            if (e is MemberAccessExpr) {
                var o = (MemberAccessExpr) e;
                return new MemberAccessExpr () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    member = o.member,
                    line = o.line, column = o.column
                };
            }
            if (e is IndexExpr) {
                var o = (IndexExpr) e;
                return new IndexExpr () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    index = clone_expr (o.index, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is DerefExpr) {
                var o = (DerefExpr) e;
                return new DerefExpr () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is AddrOfExpr) {
                var o = (AddrOfExpr) e;
                return new AddrOfExpr () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is ArrayNewExpr) {
                var o = (ArrayNewExpr) e;
                var et = o.elem_type;
                var en = o.elem_type_name;
                substitute_type (ref et, ref en, tparams, targs, targ_names);
                return new ArrayNewExpr () {
                    elem_type = et,
                    elem_type_name = en,
                    length_expr = clone_expr (o.length_expr, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is ArrayLiteralExpr) {
                var o = (ArrayLiteralExpr) e;
                var et = o.elem_type;
                var en = o.elem_type_name;
                substitute_type (ref et, ref en, tparams, targs, targ_names);
                var n = new ArrayLiteralExpr () {
                    elem_type = et,
                    elem_type_name = en,
                    line = o.line, column = o.column
                };
                foreach (var el in o.elements)
                    n.elements.add (clone_expr (el, tparams, targs, targ_names));
                return n;
            }
            if (e is StructLiteral) {
                var o = (StructLiteral) e;
                var st = ValaType.STRUCT;
                var sn = o.struct_name;
                substitute_type (ref st, ref sn, tparams, targs, targ_names);
                var n = new StructLiteral () { struct_name = sn, line = o.line, column = o.column };
                for (int i = 0; i < o.field_names.length; i++) {
                    n.field_names.add (o.field_names[i]);
                    n.field_values.add (clone_expr (o.field_values[i], tparams, targs, targ_names));
                }
                return n;
            }
            if (e is VarRef) {
                var o = (VarRef) e;
                return new VarRef () { name = o.name, is_out_arg = o.is_out_arg, line = o.line, column = o.column };
            }
            if (e is UnaryExpr) {
                var o = (UnaryExpr) e;
                return new UnaryExpr () {
                    op = o.op,
                    operand = clone_expr (o.operand, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is SizeofExpr) {
                var o = (SizeofExpr) e;
                if (o.is_type_form) {
                    var tt = o.target_type;
                    var tn = o.type_name;
                    substitute_type (ref tt, ref tn, tparams, targs, targ_names);
                    return new SizeofExpr () {
                        target_type = tt,
                        type_name = tn,
                        is_type_form = true,
                        is_packed_size = o.is_packed_size,
                        line = o.line, column = o.column
                    };
                }
                return new SizeofExpr () {
                    operand = (o.operand != null) ? clone_expr (o.operand, tparams, targs, targ_names) : null,
                    is_type_form = false,
                    is_packed_size = o.is_packed_size,
                    line = o.line, column = o.column
                };
            }
            if (e is BinaryExpr) {
                var o = (BinaryExpr) e;
                return new BinaryExpr () {
                    op = o.op,
                    left = clone_expr (o.left, tparams, targs, targ_names),
                    right = clone_expr (o.right, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is CallExpr) {
                var o = (CallExpr) e;
                var n = new CallExpr () { callee = o.callee, line = o.line, column = o.column };
                foreach (var a in o.args)
                    n.args.add (clone_expr (a, tparams, targs, targ_names));
                return n;
            }
            if (e is ClassNewExpr) {
                var o = (ClassNewExpr) e;
                var ct = ValaType.CLASS;
                var cn = o.class_name;
                substitute_type (ref ct, ref cn, tparams, targs, targ_names);
                var n = new ClassNewExpr () {
                    class_name = cn,
                    ctor_name = o.ctor_name,
                    line = o.line, column = o.column
                };
                foreach (var a in o.args)
                    n.args.add (clone_expr (a, tparams, targs, targ_names));
                for (int i = 0; i < o.init_names.length; i++) {
                    n.init_names.add (o.init_names[i]);
                    n.init_values.add (clone_expr (o.init_values[i], tparams, targs, targ_names));
                }
                return n;
            }
            if (e is MethodCallExpr) {
                var o = (MethodCallExpr) e;
                var n = new MethodCallExpr () {
                    target = (o.target != null) ? clone_expr (o.target, tparams, targs, targ_names) : null,
                    is_base_call = o.is_base_call,
                    method_name = o.method_name,
                    line = o.line, column = o.column
                };
                foreach (var a in o.args)
                    n.args.add (clone_expr (a, tparams, targs, targ_names));
                return n;
            }
            if (e is TypeCheckExpr) {
                var o = (TypeCheckExpr) e;
                var tt = o.target_type;
                var tn = o.target_type_name;
                substitute_type (ref tt, ref tn, tparams, targs, targ_names);
                return new TypeCheckExpr () {
                    op = o.op,
                    operand = clone_expr (o.operand, tparams, targs, targ_names),
                    target_type = tt,
                    target_type_name = tn,
                    line = o.line, column = o.column
                };
            }
            if (e is SliceExpr) {
                var o = (SliceExpr) e;
                return new SliceExpr () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    start = clone_expr (o.start, tparams, targs, targ_names),
                    end = clone_expr (o.end, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is VaArgExpr) {
                var o = (VaArgExpr) e;
                return new VaArgExpr () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    arg_type = o.arg_type,
                    arg_type_name = o.arg_type_name,
                    line = o.line, column = o.column
                };
            }
            if (e is TernaryExpr) {
                var o = (TernaryExpr) e;
                return new TernaryExpr () {
                    condition = clone_expr (o.condition, tparams, targs, targ_names),
                    then_expr = clone_expr (o.then_expr, tparams, targs, targ_names),
                    else_expr = clone_expr (o.else_expr, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is CoalesceExpr) {
                var o = (CoalesceExpr) e;
                return new CoalesceExpr () {
                    left = clone_expr (o.left, tparams, targs, targ_names),
                    right = clone_expr (o.right, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is IncDecExpr) {
                var o = (IncDecExpr) e;
                return new IncDecExpr () {
                    is_prefix = o.is_prefix,
                    op = o.op,
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (e is YieldExpr) {
                var o = (YieldExpr) e;
                return new YieldExpr () {
                    value = (o.value != null) ? clone_expr (o.value, tparams, targs, targ_names) : null,
                    line = o.line, column = o.column
                };
            }
            var lo = (LambdaExpr) e;
            var ln = new LambdaExpr () {
                expr_body = (lo.expr_body != null) ? clone_expr (lo.expr_body, tparams, targs, targ_names) : null,
                line = lo.line, column = lo.column
            };
            foreach (var pn in lo.param_names)
                ln.param_names.add (pn);
            foreach (var bs in lo.body)
                ln.body.add (clone_stmt (bs, tparams, targs, targ_names));
            return ln;
        }

        private Statement clone_stmt (Statement s,
                                      GenericArray<string> tparams,
                                      GenericArray<ValaType> targs,
                                      GenericArray<string> targ_names) {
            if (s is PrintStatement) {
                var o = (PrintStatement) s;
                return new PrintStatement () {
                    value = clone_expr (o.value, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is ExitStatement) {
                var o = (ExitStatement) s;
                return new ExitStatement () {
                    value = clone_expr (o.value, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is ReturnStatement) {
                var o = (ReturnStatement) s;
                return new ReturnStatement () {
                    value = (o.value != null) ? clone_expr (o.value, tparams, targs, targ_names) : null,
                    line = o.line, column = o.column
                };
            }
            if (s is VarDeclStatement) {
                var o = (VarDeclStatement) s;
                var dt = o.decl_type;
                var dn = o.decl_type_name;
                if (!o.infer_type)
                    substitute_type (ref dt, ref dn, tparams, targs, targ_names);
                return new VarDeclStatement () {
                    decl_type = dt,
                    decl_type_name = dn,
                    infer_type = o.infer_type,
                    name = o.name,
                    init = (o.init != null) ? clone_expr (o.init, tparams, targs, targ_names) : null,
                    line = o.line, column = o.column
                };
            }
            if (s is AssignStatement) {
                var o = (AssignStatement) s;
                return new AssignStatement () {
                    name = o.name,
                    value = clone_expr (o.value, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is FieldAssignStatement) {
                var o = (FieldAssignStatement) s;
                return new FieldAssignStatement () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    field_name = o.field_name,
                    op = o.op,
                    value = clone_expr (o.value, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is IndexAssignStatement) {
                var o = (IndexAssignStatement) s;
                return new IndexAssignStatement () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    index = clone_expr (o.index, tparams, targs, targ_names),
                    op = o.op,
                    value = clone_expr (o.value, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is ExprStatement) {
                var o = (ExprStatement) s;
                return new ExprStatement () {
                    expr = clone_expr (o.expr, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is BlockStatement) {
                var o = (BlockStatement) s;
                var n = new BlockStatement () { scoped = o.scoped, line = o.line, column = o.column };
                foreach (var st in o.statements)
                    n.statements.add (clone_stmt (st, tparams, targs, targ_names));
                // A swap block carries its operands for the same-type check;
                // a generic instantiation must keep them with substituted types.
                if (o.swap_a != null)
                    n.swap_a = clone_expr (o.swap_a, tparams, targs, targ_names);
                if (o.swap_b != null)
                    n.swap_b = clone_expr (o.swap_b, tparams, targs, targ_names);
                n.swap_check_idx = o.swap_check_idx;
                return n;
            }
            if (s is IfStatement) {
                var o = (IfStatement) s;
                return new IfStatement () {
                    condition = clone_expr (o.condition, tparams, targs, targ_names),
                    then_body = clone_stmt (o.then_body, tparams, targs, targ_names),
                    else_body = (o.else_body != null) ? clone_stmt (o.else_body, tparams, targs, targ_names) : null,
                    line = o.line, column = o.column
                };
            }
            if (s is WhileStatement) {
                var o = (WhileStatement) s;
                return new WhileStatement () {
                    condition = clone_expr (o.condition, tparams, targs, targ_names),
                    body = clone_stmt (o.body, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is DoWhileStatement) {
                var o = (DoWhileStatement) s;
                return new DoWhileStatement () {
                    body = clone_stmt (o.body, tparams, targs, targ_names),
                    condition = clone_expr (o.condition, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is ForStatement) {
                var o = (ForStatement) s;
                return new ForStatement () {
                    init = (o.init != null) ? clone_stmt (o.init, tparams, targs, targ_names) : null,
                    condition = (o.condition != null) ? clone_expr (o.condition, tparams, targs, targ_names) : null,
                    step = (o.step != null) ? clone_stmt (o.step, tparams, targs, targ_names) : null,
                    body = clone_stmt (o.body, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is BreakStatement)
                return new BreakStatement () { line = s.line, column = s.column };
            if (s is ContinueStatement)
                return new ContinueStatement () { line = s.line, column = s.column };
            if (s is ViewStatement) {
                var o = (ViewStatement) s;
                var vt = o.target_type;
                var vn = o.target_type_name;
                substitute_type (ref vt, ref vn, tparams, targs, targ_names);
                return new ViewStatement () {
                    target_type = vt,
                    target_type_name = vn,
                    target_is_array = o.target_is_array,
                    var_name = o.var_name,
                    source_expr = clone_expr (o.source_expr, tparams, targs, targ_names),
                    offset_expr = (o.offset_expr != null) ? clone_expr (o.offset_expr, tparams, targs, targ_names) : null,
                    body = clone_stmt (o.body, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is ForeachStatement) {
                var o = (ForeachStatement) s;
                var et = o.elem_type;
                var en = o.elem_type_name;
                if (!o.infer_type)
                    substitute_type (ref et, ref en, tparams, targs, targ_names);
                return new ForeachStatement () {
                    elem_type = et,
                    elem_type_name = en,
                    infer_type = o.infer_type,
                    is_reverse = o.is_reverse,
                    var_name = o.var_name,
                    collection = clone_expr (o.collection, tparams, targs, targ_names),
                    body = clone_stmt (o.body, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is SwitchStatement) {
                var o = (SwitchStatement) s;
                var n = new SwitchStatement () {
                    target = clone_expr (o.target, tparams, targs, targ_names),
                    has_default = o.has_default,
                    line = o.line, column = o.column
                };
                foreach (var sc in o.cases) {
                    var nsc = new SwitchCase () { line = sc.line, column = sc.column };
                    foreach (var v in sc.values)
                        nsc.values.add (clone_expr (v, tparams, targs, targ_names));
                    foreach (var bs in sc.body)
                        nsc.body.add (clone_stmt (bs, tparams, targs, targ_names));
                    n.cases.add (nsc);
                }
                foreach (var ds in o.default_body)
                    n.default_body.add (clone_stmt (ds, tparams, targs, targ_names));
                return n;
            }
            if (s is DeferStatement) {
                var o = (DeferStatement) s;
                return new DeferStatement () {
                    is_errdefer = o.is_errdefer,
                    body = clone_stmt (o.body, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            if (s is ThrowStatement) {
                var o = (ThrowStatement) s;
                return new ThrowStatement () {
                    domain_name = o.domain_name,
                    code_name = o.code_name,
                    is_light_code = o.is_light_code,
                    message = clone_expr (o.message, tparams, targs, targ_names),
                    line = o.line, column = o.column
                };
            }
            var to = (TryStatement) s;
            var tn = new TryStatement () {
                has_finally = to.has_finally,
                line = to.line, column = to.column
            };
            foreach (var st in to.try_body)
                tn.try_body.add (clone_stmt (st, tparams, targs, targ_names));
            foreach (var cc in to.catches) {
                var ncc = new CatchClause () {
                    domain_name = cc.domain_name,
                    var_name = cc.var_name,
                    line = cc.line, column = cc.column
                };
                foreach (var bs in cc.body)
                    ncc.body.add (clone_stmt (bs, tparams, targs, targ_names));
                tn.catches.add (ncc);
            }
            foreach (var fs in to.finally_body)
                tn.finally_body.add (clone_stmt (fs, tparams, targs, targ_names));
            return tn;
        }

        private Function clone_function (Function f, string new_owner,
                                         GenericArray<string> tparams,
                                         GenericArray<ValaType> targs,
                                         GenericArray<string> targ_names) {
            var rt = f.return_type;
            var rn = f.return_type_name;
            substitute_type (ref rt, ref rn, tparams, targs, targ_names);
            var nf = new Function () {
                name = f.name,
                file = f.file,
                method_name = f.method_name,
                return_type = rt,
                return_type_name = rn,
                is_virtual = f.is_virtual,
                is_override = f.is_override,
                is_abstract = f.is_abstract,
                is_static = f.is_static,
                is_ctor = f.is_ctor,
                ctor_subname = f.ctor_subname,
                is_dtor = f.is_dtor,
                has_base_call = f.has_base_call,
                has_this_call = f.has_this_call,
                this_ctor_subname = f.this_ctor_subname,
                owner_class = new_owner,
                has_body = f.has_body,
                is_async = f.is_async,
                is_asm_body = f.is_asm_body,
                asm_body = f.asm_body,
                asm_line = f.asm_line,
                asm_column = f.asm_column,
                is_noalloc = f.is_noalloc,
                is_always_inline = f.is_always_inline,
                is_arena = f.is_arena,
                is_checked_overflow = f.is_checked_overflow,
                is_wrap = f.is_wrap,
                is_bang_err = f.is_bang_err,
                return_unowned = f.return_unowned,
                line = f.line, column = f.column
            };
            foreach (var p in f.params) {
                var pt = p.param_type;
                var pn = p.type_name;
                substitute_type (ref pt, ref pn, tparams, targs, targ_names);
                nf.params.add (new Param () {
                    param_type = pt,
                    type_name = pn,
                    name = p.name,
                    unmanaged = p.unmanaged,
                    is_unowned = p.is_unowned,
                    is_ref = p.is_ref,
                    is_out = p.is_out,
                    default_value = (p.default_value != null) ? clone_expr (p.default_value, tparams, targs, targ_names) : null,
                    line = p.line, column = p.column
                });
            }
            foreach (var td in f.throws_domains)
                nf.throws_domains.add (td);
            foreach (var rq in f.requires_exprs)
                nf.requires_exprs.add (clone_expr (rq, tparams, targs, targ_names));
            foreach (var en in f.ensures_exprs)
                nf.ensures_exprs.add (clone_expr (en, tparams, targs, targ_names));
            foreach (var ba in f.base_args)
                nf.base_args.add (clone_expr (ba, tparams, targs, targ_names));
            foreach (var st in f.body)
                nf.body.add (clone_stmt (st, tparams, targs, targ_names));
            return nf;
        }

        private void synthesize_channel (GenericInstantiation inst) {
            if (find_class (inst.mangled_name) != null)
                return;
            var cd = new ClassDecl () {
                name = inst.mangled_name,
                is_defined = true
            };
            cd.fields.add (new ClassField () {
                field_type = inst.arg_types[0],
                type_name = inst.arg_type_names[0],
                name = "elem"
            });
            classes.add (cd);
        }

        private void synthesize_glib_node (GenericInstantiation inst) {
            string cn = inst.mangled_name;
            if (find_class (cn) != null)
                return;
            var et = inst.arg_types[0];
            var en = inst.arg_type_names[0];
            string nq = cn + "?";

            var cd = new ClassDecl () {
                name = cn,
                is_defined = true
            };
            cd.fields.add (new ClassField () { field_type = et, type_name = en, name = "data" });
            cd.fields.add (new ClassField () { field_type = ValaType.CLASS, type_name = nq, name = "next" });
            cd.fields.add (new ClassField () { field_type = ValaType.CLASS, type_name = nq, name = "prev", is_weak = true });
            cd.fields.add (new ClassField () { field_type = ValaType.CLASS, type_name = nq, name = "parent", is_weak = true });
            cd.fields.add (new ClassField () { field_type = ValaType.CLASS, type_name = nq, name = "children" });

            var ctor = new Function () {
                name = "__ctor",
                return_type = ValaType.VOID,
                is_ctor = true,
                owner_class = cn
            };
            ctor.params.add (new Param () { param_type = et, type_name = en, name = "data" });
            ctor.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" },
                field_name = "data",
                op = "=",
                value = new VarRef () { name = "data" }
            });
            cd.ctor = ctor;

            // append (Node<G> node) -> Node<G>
            var append_m = new Function () {
                name = "append",
                return_type = ValaType.CLASS,
                return_type_name = cn,
                owner_class = cn
            };
            append_m.params.add (new Param () { param_type = ValaType.CLASS, type_name = cn, name = "node" });
            append_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "parent", op = "=",
                value = new VarRef () { name = "this" }
            });
            append_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "next", op = "=",
                value = new NullLiteral ()
            });
            var app_if_then = new BlockStatement ();
            app_if_then.statements.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "prev", op = "=",
                value = new NullLiteral ()
            });
            app_if_then.statements.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" }, field_name = "children", op = "=",
                value = new VarRef () { name = "node" }
            });
            app_if_then.statements.add (new ReturnStatement () { value = new VarRef () { name = "node" } });
            append_m.body.add (new IfStatement () {
                condition = new BinaryExpr () {
                    op = "==",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" },
                    right = new NullLiteral ()
                },
                then_body = app_if_then
            });
            append_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.CLASS, decl_type_name = nq, name = "cur",
                init = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" }
            });
            var app_w_body = new BlockStatement ();
            app_w_body.statements.add (new AssignStatement () {
                name = "cur",
                value = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "next" }
            });
            append_m.body.add (new WhileStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "next" },
                    right = new NullLiteral ()
                },
                body = app_w_body
            });
            append_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "cur" }, field_name = "next", op = "=",
                value = new VarRef () { name = "node" }
            });
            append_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "prev", op = "=",
                value = new VarRef () { name = "cur" }
            });
            append_m.body.add (new ReturnStatement () { value = new VarRef () { name = "node" } });
            cd.methods.add (append_m);

            // prepend (Node<G> node) -> Node<G>
            var prepend_m = new Function () {
                name = "prepend",
                return_type = ValaType.CLASS,
                return_type_name = cn,
                owner_class = cn
            };
            prepend_m.params.add (new Param () { param_type = ValaType.CLASS, type_name = cn, name = "node" });
            prepend_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "parent", op = "=",
                value = new VarRef () { name = "this" }
            });
            prepend_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "prev", op = "=",
                value = new NullLiteral ()
            });
            prepend_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "node" }, field_name = "next", op = "=",
                value = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" }
            });
            var pre_if_then = new BlockStatement ();
            pre_if_then.statements.add (new FieldAssignStatement () {
                target = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" },
                field_name = "prev", op = "=",
                value = new VarRef () { name = "node" }
            });
            prepend_m.body.add (new IfStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" },
                    right = new NullLiteral ()
                },
                then_body = pre_if_then
            });
            prepend_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" }, field_name = "children", op = "=",
                value = new VarRef () { name = "node" }
            });
            prepend_m.body.add (new ReturnStatement () { value = new VarRef () { name = "node" } });
            cd.methods.add (prepend_m);

            // n_children () -> uint
            var nch_m = new Function () {
                name = "n_children",
                return_type = ValaType.INT,
                return_type_name = "uint",
                owner_class = cn
            };
            nch_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.INT, decl_type_name = "uint", name = "count",
                init = new IntLiteral () { value = 0 }
            });
            nch_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.CLASS, decl_type_name = nq, name = "cur",
                init = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" }
            });
            var nch_w = new BlockStatement ();
            nch_w.statements.add (new AssignStatement () {
                name = "count",
                value = new BinaryExpr () { op = "+", left = new VarRef () { name = "count" }, right = new IntLiteral () { value = 1 } }
            });
            nch_w.statements.add (new AssignStatement () {
                name = "cur",
                value = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "next" }
            });
            nch_m.body.add (new WhileStatement () {
                condition = new BinaryExpr () { op = "!=", left = new VarRef () { name = "cur" }, right = new NullLiteral () },
                body = nch_w
            });
            nch_m.body.add (new ReturnStatement () { value = new VarRef () { name = "count" } });
            cd.methods.add (nch_m);

            // nth_child (uint n) -> Node<G>?
            var nth_m = new Function () {
                name = "nth_child",
                return_type = ValaType.CLASS,
                return_type_name = nq,
                owner_class = cn
            };
            nth_m.params.add (new Param () { param_type = ValaType.INT, type_name = "uint", name = "n" });
            nth_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.INT, decl_type_name = "uint", name = "i",
                init = new IntLiteral () { value = 0 }
            });
            nth_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.CLASS, decl_type_name = nq, name = "cur",
                init = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" }
            });
            var nth_w = new BlockStatement ();
            var nth_if = new BlockStatement ();
            nth_if.statements.add (new ReturnStatement () { value = new VarRef () { name = "cur" } });
            nth_w.statements.add (new IfStatement () {
                condition = new BinaryExpr () { op = "==", left = new VarRef () { name = "i" }, right = new VarRef () { name = "n" } },
                then_body = nth_if
            });
            nth_w.statements.add (new AssignStatement () {
                name = "i",
                value = new BinaryExpr () { op = "+", left = new VarRef () { name = "i" }, right = new IntLiteral () { value = 1 } }
            });
            nth_w.statements.add (new AssignStatement () {
                name = "cur",
                value = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "next" }
            });
            nth_m.body.add (new WhileStatement () {
                condition = new BinaryExpr () { op = "!=", left = new VarRef () { name = "cur" }, right = new NullLiteral () },
                body = nth_w
            });
            nth_m.body.add (new ReturnStatement () { value = new NullLiteral () });
            cd.methods.add (nth_m);

            // first_child () -> Node<G>?
            var first_m = new Function () {
                name = "first_child",
                return_type = ValaType.CLASS,
                return_type_name = nq,
                owner_class = cn
            };
            first_m.body.add (new ReturnStatement () {
                value = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" }
            });
            cd.methods.add (first_m);

            // last_child () -> Node<G>?
            var last_m = new Function () {
                name = "last_child",
                return_type = ValaType.CLASS,
                return_type_name = nq,
                owner_class = cn
            };
            last_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.CLASS, decl_type_name = nq, name = "cur",
                init = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "children" }
            });
            var lc_if = new BlockStatement ();
            lc_if.statements.add (new ReturnStatement () { value = new NullLiteral () });
            last_m.body.add (new IfStatement () {
                condition = new BinaryExpr () { op = "==", left = new VarRef () { name = "cur" }, right = new NullLiteral () },
                then_body = lc_if
            });
            var lc_w = new BlockStatement ();
            lc_w.statements.add (new AssignStatement () {
                name = "cur",
                value = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "next" }
            });
            last_m.body.add (new WhileStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "next" },
                    right = new NullLiteral ()
                },
                body = lc_w
            });
            last_m.body.add (new ReturnStatement () { value = new VarRef () { name = "cur" } });
            cd.methods.add (last_m);

            // get_root () -> Node<G>
            var root_m = new Function () {
                name = "get_root",
                return_type = ValaType.CLASS,
                return_type_name = cn,
                owner_class = cn
            };
            root_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.CLASS, decl_type_name = cn, name = "cur",
                init = new VarRef () { name = "this" }
            });
            var rt_w = new BlockStatement ();
            rt_w.statements.add (new AssignStatement () {
                name = "cur",
                value = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "parent" }
            });
            root_m.body.add (new WhileStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "parent" },
                    right = new NullLiteral ()
                },
                body = rt_w
            });
            root_m.body.add (new ReturnStatement () { value = new VarRef () { name = "cur" } });
            cd.methods.add (root_m);

            // depth () -> uint
            var depth_m = new Function () {
                name = "depth",
                return_type = ValaType.INT,
                return_type_name = "uint",
                owner_class = cn
            };
            depth_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.INT, decl_type_name = "uint", name = "d",
                init = new IntLiteral () { value = 1 }
            });
            depth_m.body.add (new VarDeclStatement () {
                decl_type = ValaType.CLASS, decl_type_name = nq, name = "cur",
                init = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "parent" }
            });
            var dp_w = new BlockStatement ();
            dp_w.statements.add (new AssignStatement () {
                name = "d",
                value = new BinaryExpr () { op = "+", left = new VarRef () { name = "d" }, right = new IntLiteral () { value = 1 } }
            });
            dp_w.statements.add (new AssignStatement () {
                name = "cur",
                value = new MemberAccessExpr () { target = new VarRef () { name = "cur" }, member = "parent" }
            });
            depth_m.body.add (new WhileStatement () {
                condition = new BinaryExpr () { op = "!=", left = new VarRef () { name = "cur" }, right = new NullLiteral () },
                body = dp_w
            });
            depth_m.body.add (new ReturnStatement () { value = new VarRef () { name = "d" } });
            cd.methods.add (depth_m);

            // unlink () -> void
            var unlink_m = new Function () {
                name = "unlink",
                return_type = ValaType.VOID,
                owner_class = cn
            };
            var ul_prev_then = new BlockStatement ();
            ul_prev_then.statements.add (new FieldAssignStatement () {
                target = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "prev" },
                field_name = "next", op = "=",
                value = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "next" }
            });
            var ul_par_then = new BlockStatement ();
            ul_par_then.statements.add (new FieldAssignStatement () {
                target = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "parent" },
                field_name = "children", op = "=",
                value = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "next" }
            });
            var ul_par_if = new IfStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "parent" },
                    right = new NullLiteral ()
                },
                then_body = ul_par_then
            };
            var ul_else = new BlockStatement ();
            ul_else.statements.add (ul_par_if);
            unlink_m.body.add (new IfStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "prev" },
                    right = new NullLiteral ()
                },
                then_body = ul_prev_then,
                else_body = ul_else
            });
            var ul_next_then = new BlockStatement ();
            ul_next_then.statements.add (new FieldAssignStatement () {
                target = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "next" },
                field_name = "prev", op = "=",
                value = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "prev" }
            });
            unlink_m.body.add (new IfStatement () {
                condition = new BinaryExpr () {
                    op = "!=",
                    left = new MemberAccessExpr () { target = new VarRef () { name = "this" }, member = "next" },
                    right = new NullLiteral ()
                },
                then_body = ul_next_then
            });
            unlink_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" }, field_name = "parent", op = "=", value = new NullLiteral ()
            });
            unlink_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" }, field_name = "prev", op = "=", value = new NullLiteral ()
            });
            unlink_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" }, field_name = "next", op = "=", value = new NullLiteral ()
            });
            cd.methods.add (unlink_m);

            classes.add (cd);
        }

        private void synthesize_generic_array (GenericInstantiation inst) {
            if (find_class (inst.mangled_name) != null)
                return;
            var et = inst.arg_types[0];
            var en = inst.arg_type_names[0];
            string arr_elem_name;
            if (et == ValaType.STRING && en.has_suffix ("?"))
                arr_elem_name = "?";
            else if (et == ValaType.CLASS || et == ValaType.ENUM || et == ValaType.INTERFACE
                     || (et == ValaType.ERROR && en != "")
                     || (et == ValaType.INT && en != ""))
                arr_elem_name = en;
            else
                arr_elem_name = et.label ();

            var cd = new ClassDecl () {
                name = inst.mangled_name,
                is_defined = true
            };
            cd.fields.add (new ClassField () {
                field_type = ValaType.ARRAY,
                type_name = arr_elem_name,
                name = "data"
            });
            cd.fields.add (new ClassField () {
                field_type = ValaType.INT,
                type_name = "",
                name = "length"
            });

            var ctor = new Function () {
                name = "__ctor",
                return_type = ValaType.VOID,
                is_ctor = true,
                owner_class = inst.mangled_name
            };
            ctor.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" },
                field_name = "data",
                op = "=",
                value = new ArrayNewExpr () {
                    elem_type = et,
                    elem_type_name = en,
                    length_expr = new IntLiteral () { value = 8 }
                }
            });
            ctor.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" },
                field_name = "length",
                op = "=",
                value = new IntLiteral () { value = 0 }
            });
            cd.ctor = ctor;

            var add_m = new Function () {
                name = "add",
                return_type = ValaType.VOID,
                owner_class = inst.mangled_name
            };
            add_m.params.add (new Param () {
                param_type = et,
                type_name = en,
                name = "item"
            });
            var grow_if = new IfStatement () {
                condition = new BinaryExpr () {
                    op = ">=",
                    left = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    },
                    right = new MemberAccessExpr () {
                        target = new MemberAccessExpr () {
                            target = new VarRef () { name = "this" },
                            member = "data"
                        },
                        member = "length"
                    }
                }
            };
            var then_blk = new BlockStatement ();
            then_blk.statements.add (new VarDeclStatement () {
                infer_type = true,
                name = "grown",
                init = new ArrayNewExpr () {
                    elem_type = et,
                    elem_type_name = en,
                    length_expr = new BinaryExpr () {
                        op = "*",
                        left = new MemberAccessExpr () {
                            target = new MemberAccessExpr () {
                                target = new VarRef () { name = "this" },
                                member = "data"
                            },
                            member = "length"
                        },
                        right = new IntLiteral () { value = 2 }
                    }
                }
            });
            var copy_loop = new ForStatement () {
                init = new VarDeclStatement () {
                    decl_type = ValaType.INT,
                    name = "i",
                    init = new IntLiteral () { value = 0 }
                },
                condition = new BinaryExpr () {
                    op = "<",
                    left = new VarRef () { name = "i" },
                    right = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    }
                },
                step = new AssignStatement () {
                    name = "i",
                    value = new BinaryExpr () {
                        op = "+",
                        left = new VarRef () { name = "i" },
                        right = new IntLiteral () { value = 1 }
                    }
                }
            };
            var copy_body = new BlockStatement ();
            copy_body.statements.add (new IndexAssignStatement () {
                target = new VarRef () { name = "grown" },
                index = new VarRef () { name = "i" },
                op = "=",
                value = new IndexExpr () {
                    target = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "data"
                    },
                    index = new VarRef () { name = "i" }
                }
            });
            copy_loop.body = copy_body;
            then_blk.statements.add (copy_loop);
            then_blk.statements.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" },
                field_name = "data",
                op = "=",
                value = new VarRef () { name = "grown" }
            });
            grow_if.then_body = then_blk;
            add_m.body.add (grow_if);
            add_m.body.add (new IndexAssignStatement () {
                target = new MemberAccessExpr () {
                    target = new VarRef () { name = "this" },
                    member = "data"
                },
                index = new MemberAccessExpr () {
                    target = new VarRef () { name = "this" },
                    member = "length"
                },
                op = "=",
                value = new VarRef () { name = "item" }
            });
            add_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" },
                field_name = "length",
                op = "=",
                value = new BinaryExpr () {
                    op = "+",
                    left = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    },
                    right = new IntLiteral () { value = 1 }
                }
            });
            cd.methods.add (add_m);

            var rem_m = new Function () {
                name = "remove_index",
                return_type = ValaType.VOID,
                owner_class = inst.mangled_name
            };
            rem_m.params.add (new Param () {
                param_type = ValaType.INT,
                type_name = "",
                name = "index"
            });
            var rem_loop = new ForStatement () {
                init = new VarDeclStatement () {
                    decl_type = ValaType.INT,
                    name = "i",
                    init = new VarRef () { name = "index" }
                },
                condition = new BinaryExpr () {
                    op = "<",
                    left = new BinaryExpr () {
                        op = "+",
                        left = new VarRef () { name = "i" },
                        right = new IntLiteral () { value = 1 }
                    },
                    right = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    }
                },
                step = new AssignStatement () {
                    name = "i",
                    value = new BinaryExpr () {
                        op = "+",
                        left = new VarRef () { name = "i" },
                        right = new IntLiteral () { value = 1 }
                    }
                }
            };
            var rem_body = new BlockStatement ();
            rem_body.statements.add (new IndexAssignStatement () {
                target = new MemberAccessExpr () {
                    target = new VarRef () { name = "this" },
                    member = "data"
                },
                index = new VarRef () { name = "i" },
                op = "=",
                value = new IndexExpr () {
                    target = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "data"
                    },
                    index = new BinaryExpr () {
                        op = "+",
                        left = new VarRef () { name = "i" },
                        right = new IntLiteral () { value = 1 }
                    }
                }
            });
            rem_loop.body = rem_body;
            rem_m.body.add (rem_loop);
            rem_m.body.add (new FieldAssignStatement () {
                target = new VarRef () { name = "this" },
                field_name = "length",
                op = "=",
                value = new BinaryExpr () {
                    op = "-",
                    left = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    },
                    right = new IntLiteral () { value = 1 }
                }
            });
            if (et == ValaType.STRING && !en.has_suffix ("?")) {
                rem_m.body.add (new IndexAssignStatement () {
                    target = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "data"
                    },
                    index = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    },
                    op = "=",
                    value = new StringLiteral () { value = "" }
                });
            } else if ((et == ValaType.CLASS || et == ValaType.INTERFACE || et == ValaType.ARRAY || et == ValaType.ERROR || et == ValaType.STRING) && en.has_suffix ("?")) {
                rem_m.body.add (new IndexAssignStatement () {
                    target = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "data"
                    },
                    index = new MemberAccessExpr () {
                        target = new VarRef () { name = "this" },
                        member = "length"
                    },
                    op = "=",
                    value = new NullLiteral ()
                });
            }
            cd.methods.add (rem_m);
            classes.add (cd);
        }

        // A generic function is monomorphized per concrete argument list, just
        // like a generic class: the template is cloned with `T` replaced.
        public Function? instantiate_function (Function tmpl,
                                                       GenericArray<ValaType> targs,
                                                       GenericArray<string> targ_names,
                                                       string mangled_name) {
            foreach (var f in functions) {
                if (f.name == mangled_name)
                    return f;
            }
            var nf = clone_function (tmpl, "", tmpl.type_params, targs, targ_names);
            nf.name = mangled_name;
            nf.method_name = mangled_name;
            nf.is_generic_template = false;
            functions.add (nf);
            monomorphize_all ();
            return nf;
        }

        private string substitute_mangled_type_ref (string raw_name,
                                                  GenericArray<string> tparams,
                                                  GenericArray<ValaType> targs,
                                                  GenericArray<string> targ_names) {
            if (raw_name == "")
                return "";
            unowned var sub = find_instantiation_by_mangled (raw_name);
            if (sub == null || !sub.has_type_param)
                return raw_name;
            var ntypes = new GenericArray<ValaType> ();
            var nnames = new GenericArray<string> ();
            for (int j = 0; j < sub.arg_types.length; j++) {
                var at = sub.arg_types[j];
                var an = sub.arg_type_names[j];
                substitute_type (ref at, ref an, tparams, targs, targ_names);
                ntypes.add (at);
                nnames.add (an);
            }
            return request_instantiation (sub.template_name, sub.is_struct, ntypes, nnames,
                                          sub.is_interface, sub.is_delegate);
        }

        public void monomorphize_all () {
            for (; monomorphized_cursor < instantiations.length; monomorphized_cursor++) {
                if (monomorphized_cursor >= MAX_GENERIC_INSTANTIATIONS)
                    Host.panic ("generic instantiation limit exceeded (possible cyclic generic type)");
                int ii = monomorphized_cursor;
                var inst = instantiations[ii];
                if (inst.has_type_param)
                    continue;
                if (inst.template_name == "GenericArray") {
                    if (inst.arg_types.length == 1)
                        synthesize_generic_array (inst);
                    continue;
                }
                if (inst.template_name == "Channel") {
                    if (inst.arg_types.length == 1)
                        synthesize_channel (inst);
                    continue;
                }
                if (inst.template_name == "Node") {
                    if (inst.arg_types.length == 1)
                        synthesize_glib_node (inst);
                    continue;
                }
                if (inst.is_delegate) {
                    unowned var tmpl_dd = find_delegate (inst.template_name);
                    if (tmpl_dd == null || tmpl_dd.type_params.length != inst.arg_types.length)
                        continue;
                    if (find_delegate (inst.mangled_name) != null)
                        continue;
                    var rt = tmpl_dd.return_type;
                    var rn = tmpl_dd.return_type_name;
                    substitute_type (ref rt, ref rn, tmpl_dd.type_params, inst.arg_types, inst.arg_type_names);
                    var ndd = new DelegateDecl () {
                        name = inst.mangled_name,
                        is_defined = tmpl_dd.is_defined,
                        is_generic_template = false,
                        return_type = rt,
                        return_type_name = rn,
                        line = tmpl_dd.line,
                        column = tmpl_dd.column
                    };
                    foreach (var td in tmpl_dd.throws_domains)
                        ndd.throws_domains.add (td);
                    foreach (var p in tmpl_dd.params) {
                        var pt = p.param_type;
                        var pn = p.type_name;
                        substitute_type (ref pt, ref pn, tmpl_dd.type_params, inst.arg_types, inst.arg_type_names);
                        ndd.params.add (new Param () {
                            param_type = pt,
                            type_name = pn,
                            name = p.name,
                            is_ref = p.is_ref,
                            is_out = p.is_out,
                            unmanaged = p.unmanaged
                        });
                    }
                    delegates.add (ndd);
                    register_delegate_struct (inst.mangled_name);
                    continue;
                }
                if (inst.is_interface) {
                    unowned var tmpl_it = find_interface (inst.template_name);
                    if (tmpl_it == null || tmpl_it.type_params.length != inst.arg_types.length)
                        continue;
                    if (find_interface (inst.mangled_name) != null)
                        continue;
                    var nit = new InterfaceDecl () {
                        name = inst.mangled_name,
                        iface_id = InterfaceDecl.compute_iface_id (inst.mangled_name),
                        is_defined = true,
                        line = tmpl_it.line,
                        column = tmpl_it.column
                    };
                    foreach (var pn in tmpl_it.prereq_names)
                        nit.prereq_names.add (substitute_mangled_type_ref (pn, tmpl_it.type_params, inst.arg_types, inst.arg_type_names));
                    foreach (var m in tmpl_it.methods)
                        nit.methods.add (clone_function (m, inst.mangled_name, tmpl_it.type_params, inst.arg_types, inst.arg_type_names));
                    interfaces.add (nit);
                    continue;
                }
                if (inst.is_struct) {
                    unowned var tmpl_sd = find_struct (inst.template_name);
                    if (tmpl_sd == null || tmpl_sd.type_params.length != inst.arg_types.length)
                        continue;
                    if (find_struct (inst.mangled_name) != null)
                        continue;
                    var nsd = new StructDecl () {
                        name = inst.mangled_name,
                        file = tmpl_sd.file,
                        is_defined = tmpl_sd.is_defined,
                        line = tmpl_sd.line,
                        column = tmpl_sd.column
                    };
                    foreach (var fld in tmpl_sd.fields) {
                        var ft = fld.field_type;
                        var fn = fld.type_name;
                        substitute_type (ref ft, ref fn, tmpl_sd.type_params, inst.arg_types, inst.arg_type_names);
                        nsd.fields.add (new StructField () {
                            field_type = ft,
                            type_name = fn,
                            name = fld.name,
                            line = fld.line,
                            column = fld.column
                        });
                    }
                    foreach (var m in tmpl_sd.methods)
                        nsd.methods.add (clone_function (m, inst.mangled_name, tmpl_sd.type_params, inst.arg_types, inst.arg_type_names));
                    structs.add (nsd);
                } else {
                    unowned var tmpl_cd = find_class (inst.template_name);
                    if (tmpl_cd == null || tmpl_cd.type_params.length != inst.arg_types.length)
                        continue;
                    if (find_class (inst.mangled_name) != null)
                        continue;
                    var ncd = new ClassDecl () {
                        name = inst.mangled_name,
                        file = tmpl_cd.file,
                        base_name = substitute_mangled_type_ref (tmpl_cd.base_name, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names),
                        is_abstract = tmpl_cd.is_abstract,
                        is_defined = tmpl_cd.is_defined,
                        line = tmpl_cd.line,
                        column = tmpl_cd.column
                    };
                    foreach (var iname in tmpl_cd.iface_names)
                        ncd.iface_names.add (substitute_mangled_type_ref (iname, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names));
                    foreach (var fld in tmpl_cd.fields) {
                        var ft = fld.field_type;
                        var fn = fld.type_name;
                        substitute_type (ref ft, ref fn, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names);
                        ncd.fields.add (new ClassField () {
                            field_type = ft,
                            type_name = fn,
                            name = fld.name,
                            is_weak = fld.is_weak,
                            init = (fld.init != null) ? clone_expr (fld.init, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names) : null,
                            line = fld.line,
                            column = fld.column
                        });
                    }
                    foreach (var m in tmpl_cd.methods)
                        ncd.methods.add (clone_function (m, inst.mangled_name, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names));
                    if (tmpl_cd.ctor != null)
                        ncd.ctor = clone_function (tmpl_cd.ctor, inst.mangled_name, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names);
                    foreach (var nc in tmpl_cd.named_ctors)
                        ncd.named_ctors.add (clone_function (nc, inst.mangled_name, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names));
                    if (tmpl_cd.dtor != null)
                        ncd.dtor = clone_function (tmpl_cd.dtor, inst.mangled_name, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names);
                    foreach (var sd in tmpl_cd.signals) {
                        var nsd_sig = new SignalDecl () {
                            name = sd.name,
                            handler_delegate_name = sd.handler_delegate_name,
                            line = sd.line,
                            column = sd.column
                        };
                        foreach (var p in sd.params) {
                            var pt = p.param_type;
                            var pn = p.type_name;
                            substitute_type (ref pt, ref pn, tmpl_cd.type_params, inst.arg_types, inst.arg_type_names);
                            nsd_sig.params.add (new Param () {
                                param_type = pt,
                                type_name = pn,
                                name = p.name,
                                is_ref = p.is_ref,
                                is_out = p.is_out,
                                unmanaged = p.unmanaged
                            });
                        }
                        ncd.signals.add (nsd_sig);
                    }
                    classes.add (ncd);
                }
            }
        }
    }

    // A program-level variable. Literal initializers only: there is no
    // constant folding yet, and runtime initialization would need startup
    // code before main.
    public class GlobalVar : Object {
        public ValaType var_type { get; set; default = ValaType.INT; }
        public string file { get; set; default = ""; }
        public string var_type_name { get; set; default = ""; }
        public string name { get; set; }
        public int64 value { get; set; }
        public string str_value { get; set; default = ""; }
        public Expr? init_expr { get; set; default = null; }
        public bool initialized { get; set; }   // false: zero (.bss) for int/bool/enum/struct, "" for string
        public int line { get; set; }
        public int column { get; set; }
    }

    // Pure-integer IEEE-754 decimal-to-binary32/binary64 converter so float
    // literal bit patterns are deterministic across stage 0 and self-hosted stages.
    public sealed class Ieee754 : Object {
        private const int LIMB_BITS = 28;
        private const int64 LIMB_BASE = 1 << LIMB_BITS;

        private static int trim_len (int64[] a, int len) {
            while (len > 1 && a[len - 1] == 0)
                len--;
            return len;
        }

        private static int cmp_limbs (int64[] a, int alen, int64[] b, int blen) {
            alen = trim_len (a, alen);
            blen = trim_len (b, blen);
            if (alen != blen)
                return (alen > blen) ? 1 : -1;
            for (int i = alen - 1; i >= 0; i--) {
                if (a[i] != b[i])
                    return (a[i] > b[i]) ? 1 : -1;
            }
            return 0;
        }

        private static int bit_len (int64[] a, int len) {
            len = trim_len (a, len);
            int64 top = a[len - 1];
            if (top == 0)
                return 0;
            int b = (len - 1) * LIMB_BITS;
            while (top > 0) {
                b++;
                top >>= 1;
            }
            return b;
        }

        private static void ensure_cap (ref int64[] a, int need) {
            if (a.length >= need)
                return;
            var nc = a.length * 2;
            while (nc < need)
                nc *= 2;
            var na = new int64[nc];
            for (int i = 0; i < a.length; i++)
                na[i] = a[i];
            a = na;
        }

        private static void mul_add_small (ref int64[] a, ref int len, int64 mul, int64 add) {
            int64 carry = add;
            for (int i = 0; i < len; i++) {
                int64 v = a[i] * mul + carry;
                a[i] = v % LIMB_BASE;
                carry = v / LIMB_BASE;
            }
            while (carry > 0) {
                ensure_cap (ref a, len + 1);
                a[len++] = carry % LIMB_BASE;
                carry /= LIMB_BASE;
            }
        }

        private static void shl_limbs (ref int64[] a, ref int len, int bits) {
            if (bits <= 0)
                return;
            int word_shift = bits / LIMB_BITS;
            int bit_shift = bits % LIMB_BITS;
            int new_len = len + word_shift + 1;
            ensure_cap (ref a, new_len);
            if (word_shift > 0) {
                for (int i = len - 1; i >= 0; i--)
                    a[i + word_shift] = a[i];
                for (int i = 0; i < word_shift; i++)
                    a[i] = 0;
                len += word_shift;
            }
            if (bit_shift > 0) {
                int64 carry = 0;
                int64 mask = LIMB_BASE - 1;
                int rshift = LIMB_BITS - bit_shift;
                for (int i = word_shift; i < len; i++) {
                    int64 cur = a[i];
                    a[i] = ((cur << bit_shift) & mask) | carry;
                    carry = cur >> rshift;
                }
                if (carry > 0) {
                    ensure_cap (ref a, len + 1);
                    a[len++] = carry;
                }
            }
            len = trim_len (a, len);
        }

        private static void sub_limbs (int64[] a, ref int alen, int64[] b, int blen) {
            int64 borrow = 0;
            for (int i = 0; i < alen; i++) {
                int64 bv = (i < blen) ? b[i] : 0;
                int64 diff = a[i] - bv - borrow;
                if (diff < 0) {
                    diff += LIMB_BASE;
                    borrow = 1;
                } else {
                    borrow = 0;
                }
                a[i] = diff;
            }
            alen = trim_len (a, alen);
        }

        private static int64[] clone_limbs (int64[] a, int len, out int out_len) {
            var r = new int64[len + 4];
            for (int i = 0; i < len; i++)
                r[i] = a[i];
            out_len = len;
            return r;
        }

        private static void mul_pow10 (ref int64[] a, ref int len, int exp) {
            while (exp >= 8) {
                mul_add_small (ref a, ref len, 100000000, 0);
                exp -= 8;
            }
            int64 p = 1;
            while (exp > 0) {
                p *= 10;
                exp--;
            }
            if (p > 1)
                mul_add_small (ref a, ref len, p, 0);
        }

        public static uint64 parse_bits (string raw, out bool is_f32) {
            int n = raw.length;
            is_f32 = false;
            if (n > 0 && (raw[n - 1] == 'f' || raw[n - 1] == 'F')) {
                is_f32 = true;
                n--;
            }

            var num = new int64[16];
            int num_len = 1;
            int exp10 = 0;
            bool seen_dot = false;
            int sig_digits = 0;
            int i = 0;
            while (i < n && raw[i] != 'e' && raw[i] != 'E') {
                uint8 ch = raw[i];
                if (ch == '.') {
                    seen_dot = true;
                } else if (ch >= '0' && ch <= '9') {
                    int d = (int) (ch - '0');
                    if (sig_digits > 0 || d != 0) {
                        if (sig_digits < 38) {
                            mul_add_small (ref num, ref num_len, 10, d);
                            sig_digits++;
                            if (seen_dot)
                                exp10--;
                        } else if (!seen_dot) {
                            exp10++;
                        }
                    } else if (seen_dot) {
                        exp10--;
                    }
                }
                i++;
            }
            if (i < n && (raw[i] == 'e' || raw[i] == 'E')) {
                i++;
                bool neg_e = false;
                if (i < n && (raw[i] == '+' || raw[i] == '-')) {
                    neg_e = (raw[i] == '-');
                    i++;
                }
                int ev = 0;
                while (i < n) {
                    uint8 ch = raw[i];
                    if (ch >= '0' && ch <= '9') {
                        if (ev < 100000)
                            ev = ev * 10 + (int) (ch - '0');
                    }
                    i++;
                }
                exp10 += neg_e ? -ev : ev;
            }

            if (sig_digits == 0)
                return 0;

            int p = is_f32 ? 24 : 53;
            int bias = is_f32 ? 127 : 1023;
            int min_exp = is_f32 ? -126 : -1022;
            int max_exp = is_f32 ? 127 : 1023;
            uint64 inf_bits = is_f32 ? (uint64) 0x7F800000 : (uint64) 0x7FF0000000000000;

            int total_exp10 = exp10 + sig_digits;
            if (total_exp10 > (is_f32 ? 42 : 315))
                return inf_bits;
            if (total_exp10 < (is_f32 ? -50 : -330))
                return 0;

            var den = new int64[16];
            den[0] = 1;
            int den_len = 1;
            if (exp10 > 0)
                mul_pow10 (ref num, ref num_len, exp10);
            else if (exp10 < 0)
                mul_pow10 (ref den, ref den_len, -exp10);

            int exp2 = bit_len (num, num_len) - bit_len (den, den_len);
            if (exp2 < min_exp)
                exp2 = min_exp;
            if (exp2 > max_exp + 1)
                return inf_bits;

            int shift = (p - 1) - exp2;
            if (shift > 0)
                shl_limbs (ref num, ref num_len, shift);
            else if (shift < 0)
                shl_limbs (ref den, ref den_len, -shift);

            // Adjust exp2 by at most 1 so 2^(p-1) <= num/den < 2^p (when not subnormal).
            int top_cmp_len = 0;
            var den_p = clone_limbs (den, den_len, out top_cmp_len);
            shl_limbs (ref den_p, ref top_cmp_len, p);
            while (cmp_limbs (num, num_len, den_p, top_cmp_len) >= 0) {
                shl_limbs (ref den, ref den_len, 1);
                shl_limbs (ref den_p, ref top_cmp_len, 1);
                exp2++;
                if (exp2 > max_exp)
                    return inf_bits;
            }
            if (exp2 > min_exp) {
                int lo_len = 0;
                var den_lo = clone_limbs (den, den_len, out lo_len);
                shl_limbs (ref den_lo, ref lo_len, p - 1);
                while (exp2 > min_exp && cmp_limbs (num, num_len, den_lo, lo_len) < 0) {
                    shl_limbs (ref num, ref num_len, 1);
                    exp2--;
                }
            }

            // Long division for `p` quotient bits: num / den < 2^p.
            int64 q = 0;
            for (int bit = p - 1; bit >= 0; bit--) {
                int slen = 0;
                var shifted = clone_limbs (den, den_len, out slen);
                shl_limbs (ref shifted, ref slen, bit);
                if (cmp_limbs (num, num_len, shifted, slen) >= 0) {
                    sub_limbs (num, ref num_len, shifted, slen);
                    q |= ((int64) 1 << bit);
                }
            }

            // Round to nearest, ties to even.
            shl_limbs (ref num, ref num_len, 1);
            int rc = cmp_limbs (num, num_len, den, den_len);
            if (rc > 0 || (rc == 0 && (q & 1) != 0))
                q++;
            int64 limit = ((int64) 1 << p);
            if (q >= limit) {
                q >>= 1;
                exp2++;
            }
            if (exp2 > max_exp)
                return inf_bits;

            int64 norm_bit = ((int64) 1 << (p - 1));
            int64 biased_exp = (q < norm_bit) ? 0 : (int64) (exp2 + bias);
            int64 mant = q & (norm_bit - 1);
            return ((uint64) biased_exp << (p - 1)) | (uint64) mant;
        }
    }

    // Reciprocal of an integer constant divisor: the quotient is
    // mulhi_u (x, multiplier) >> shift, so `idiv` (20-40 cycles, and a hard
    // rax/rdx constraint in the register allocator) is not needed.
    //
    // Granlund & Montgomery (1994), Theorem 4.2 / Warren, Hacker's Delight
    // §10-8: with p = 64 + s and m = floor (2^p / d) + 1, the identity
    // floor (m*x / 2^p) = floor (x / d) holds for every 0 <= x < 2^64 as soon
    // as m*d - 2^p <= 2^s. `get ()` checks that bound exactly and returns null
    // otherwise, so callers that honour the null never change a result.
    public class DivReciprocal : Object {
        public uint64 multiplier { get; set; }
        public int shift { get; set; }

        public static DivReciprocal? lookup (int64 divisor) {
            if (divisor < 2)
                return null;
            uint64 d = (uint64) divisor;
            if ((d & (d - 1)) == 0)
                return null;                     // power of two: a shift is cheaper
            for (int s = 0; s < 64; s++) {
                uint64 pow2_s = ((uint64) 1) << s;
                if (pow2_s >= d)
                    break;                       // multiplier would not fit in 64 bits
                uint64 m = div_128_by_64 (pow2_s, 0, d) + 1;
                uint64 hi;
                uint64 lo;
                mul_64x64 (m, d, out hi, out lo);
                // err = m*d - 2^(64+s), require 0 < err <= 2^s.
                if (hi != pow2_s)
                    continue;
                if (lo > pow2_s)
                    continue;
                var r = new DivReciprocal ();
                r.multiplier = m;
                r.shift = s;
                return r;
            }
            return null;
        }

        // floor ((hi*2^64 + lo) / d) for a quotient that fits in 64 bits.
        private static uint64 div_128_by_64 (uint64 hi, uint64 lo, uint64 d) {
            uint64 q = 0;
            uint64 rem = 0;
            for (int i = 127; i >= 0; i--) {
                uint64 bit = (i >= 64) ? ((hi >> (i - 64)) & 1) : ((lo >> i) & 1);
                bool carry = (rem >> 63) != 0;
                rem = (rem << 1) | bit;
                if (carry || rem >= d) {
                    // Correct even with `carry`: the true value is 2^64 + rem
                    // and 2^64 + rem - d is exactly rem - d modulo 2^64.
                    rem = rem - d;
                    if (i < 64)
                        q = q | (((uint64) 1) << i);
                }
            }
            return q;
        }

        private static void mul_64x64 (uint64 a, uint64 b, out uint64 hi, out uint64 lo) {
            uint64 al = a & 0xFFFFFFFF;
            uint64 ah = a >> 32;
            uint64 bl = b & 0xFFFFFFFF;
            uint64 bh = b >> 32;
            uint64 ll = al * bl;
            uint64 lh = al * bh;
            uint64 hl = ah * bl;
            uint64 hh = ah * bh;
            uint64 mid = (ll >> 32) + (lh & 0xFFFFFFFF) + (hl & 0xFFFFFFFF);
            lo = (mid << 32) | (ll & 0xFFFFFFFF);
            hi = hh + (lh >> 32) + (hl >> 32) + (mid >> 32);
        }
    }
}
