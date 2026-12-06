// Pure-Vala Gio.Converter, ConverterInputStream, ConverterOutputStream, and LineDisciplineConverter.
using GLib;

namespace Gio {

    public enum ConverterResult {
        ERROR = 0,
        CONVERTED = 1,
        FINISHED = 2,
        FLUSHED = 3
    }

    public enum ConverterFlags {
        NO_FLAGS = 0,
        INPUT_AT_END = 1,
        FLUSH = 2
    }

    public interface Converter : Object {
        public abstract ConverterResult convert (uint8[] inbuf, uint8[] outbuf,
                                                 ConverterFlags flags,
                                                 out int bytes_read,
                                                 out int bytes_written) throws IOError;
        public abstract void reset ();
    }

    /**
     * Streaming byte converter for Contract A devices (/dev/serial0, /dev/console).
     * Normalizes CR / CRLF -> LF (input) or LF -> CRLF (output).
     */
    public class LineDisciplineConverter : Object, Converter {
        private bool to_crlf;
        private bool prev_cr = false;

        public LineDisciplineConverter (bool to_crlf = false) {
            this.to_crlf = to_crlf;
        }

        public void reset () {
            prev_cr = false;
        }

        public ConverterResult convert (uint8[] inbuf, uint8[] outbuf,
                                        ConverterFlags flags,
                                        out int bytes_read,
                                        out int bytes_written) throws IOError {
            int ri = 0;
            int wi = 0;
            while (ri < inbuf.length && wi < outbuf.length) {
                uint8 c = inbuf[ri];
                if (to_crlf) {
                    if (c == '\n') {
                        if (wi + 1 >= outbuf.length)
                            break;
                        outbuf[wi++] = (uint8) '\r';
                        outbuf[wi++] = (uint8) '\n';
                        ri++;
                    } else {
                        outbuf[wi++] = c;
                        ri++;
                    }
                } else {
                    if (c == '\r') {
                        outbuf[wi++] = (uint8) '\n';
                        prev_cr = true;
                        ri++;
                    } else if (c == '\n' && prev_cr) {
                        prev_cr = false;
                        ri++;
                    } else {
                        prev_cr = false;
                        outbuf[wi++] = c;
                        ri++;
                    }
                }
            }
            bytes_read = ri;
            bytes_written = wi;
            if ((flags & ConverterFlags.INPUT_AT_END) != 0 && ri == inbuf.length)
                return ConverterResult.FINISHED;
            if ((flags & ConverterFlags.FLUSH) != 0 && ri == inbuf.length)
                return ConverterResult.FLUSHED;
            return ConverterResult.CONVERTED;
        }
    }

    public class ConverterInputStream : FilterInputStream {
        private Converter converter;
        private uint8[] raw_buf = new uint8[4096];
        private int raw_len = 0;
        private bool eof = false;

        public ConverterInputStream (InputStream base_stream, Converter converter) : base (base_stream) {
            this.converter = converter;
        }

        public Converter get_converter () {
            return converter;
        }

        public override int read (uint8[] buffer, Cancellable? cancellable = null) throws IOError {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Operation was cancelled");
            if (closed)
                throw new IOError.CLOSED ("Stream is already closed");
            if (buffer.length == 0)
                return 0;

            while (true) {
                if (raw_len == 0 && !eof) {
                    int n = base_stream.read (raw_buf, cancellable);
                    if (n <= 0)
                        eof = true;
                    else
                        raw_len = n;
                }

                var slice = new uint8[raw_len];
                for (int i = 0; i < raw_len; i++)
                    slice[i] = raw_buf[i];
                ConverterFlags fl = eof ? ConverterFlags.INPUT_AT_END : ConverterFlags.NO_FLAGS;
                int br = 0;
                int bw = 0;
                converter.convert (slice, buffer, fl, out br, out bw);

                if (br > 0) {
                    int rem = raw_len - br;
                    for (int i = 0; i < rem; i++)
                        raw_buf[i] = raw_buf[br + i];
                    raw_len = rem;
                }
                if (bw > 0)
                    return bw;
                if (eof)
                    return 0;
            }
        }
    }

    public class ConverterOutputStream : FilterOutputStream {
        private Converter converter;
        private uint8[] out_buf = new uint8[4096];

        public ConverterOutputStream (OutputStream base_stream, Converter converter) : base (base_stream) {
            this.converter = converter;
        }

        public Converter get_converter () {
            return converter;
        }

        public override int write (uint8[] buffer, Cancellable? cancellable = null) throws IOError {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Operation was cancelled");
            if (closed)
                throw new IOError.CLOSED ("Stream is already closed");
            if (buffer.length == 0)
                return 0;

            int br = 0;
            int bw = 0;
            converter.convert (buffer, out_buf, ConverterFlags.NO_FLAGS, out br, out bw);
            if (bw > 0) {
                var chunk = new uint8[bw];
                for (int i = 0; i < bw; i++)
                    chunk[i] = out_buf[i];
                int wrote = 0;
                base_stream.write_all (chunk, out wrote, cancellable);
            }
            return br;
        }

        public override bool flush (Cancellable? cancellable = null) throws IOError {
            int br = 0;
            int bw = 0;
            var empty = new uint8[0];
            converter.convert (empty, out_buf, ConverterFlags.FLUSH, out br, out bw);
            if (bw > 0) {
                var chunk = new uint8[bw];
                for (int i = 0; i < bw; i++)
                    chunk[i] = out_buf[i];
                int wrote = 0;
                base_stream.write_all (chunk, out wrote, cancellable);
            }
            return base_stream.flush (cancellable);
        }
    }

    public enum ZlibCompressorFormat {
        ZLIB = 0,
        GZIP = 1,
        RAW = 2
    }

    /**
     * Pure-Vala RFC 1950 (zlib) / RFC 1951 (deflate) / RFC 1952 (gzip) decompressor.
     * Supports stored blocks (BTYPE=0), fixed Huffman (BTYPE=1), and dynamic Huffman (BTYPE=2).
     */
    public class ZlibDecompressor : Object, Converter {
        private const int DEFAULT_MAX_DECOMPRESSED_BYTES = 64 * 1024 * 1024;
        private ZlibCompressorFormat format;
        private uint8[] in_acc;
        private int in_len = 0;
        private uint8[] out_acc;
        private int out_pos = 0;
        private bool decoded = false;

        public ZlibDecompressor (ZlibCompressorFormat format = ZlibCompressorFormat.ZLIB) {
            this.format = format;
            this.in_acc = new uint8[256];
            this.out_acc = new uint8[0];
        }

        public void reset () {
            in_len = 0;
            out_pos = 0;
            out_acc = new uint8[0];
            decoded = false;
        }

        public ConverterResult convert (uint8[] inbuf, uint8[] outbuf,
                                        ConverterFlags flags,
                                        out int bytes_read,
                                        out int bytes_written) throws IOError {
            if (inbuf.length > 0) {
                if (in_len + inbuf.length > in_acc.length) {
                    int ncap = in_acc.length * 2;
                    while (ncap < in_len + inbuf.length) ncap *= 2;
                    var nxt = new uint8[ncap];
                    for (int i = 0; i < in_len; i++) nxt[i] = in_acc[i];
                    in_acc = nxt;
                }
                for (int i = 0; i < inbuf.length; i++) in_acc[in_len++] = inbuf[i];
            }
            bytes_read = inbuf.length;
            bytes_written = 0;

            if (!decoded && ((flags & ConverterFlags.INPUT_AT_END) != 0 || inbuf.length == 0)) {
                var slice = new uint8[in_len];
                for (int i = 0; i < in_len; i++) slice[i] = in_acc[i];
                out_acc = decompress_all (slice, format);
                decoded = true;
            }
            if (decoded && out_pos < out_acc.length) {
                int avail = out_acc.length - out_pos;
                int n = (avail < outbuf.length) ? avail : outbuf.length;
                for (int i = 0; i < n; i++) outbuf[i] = out_acc[out_pos++];
                bytes_written = n;
                if (out_pos >= out_acc.length) return ConverterResult.FINISHED;
                return ConverterResult.CONVERTED;
            }
            if (decoded && out_pos >= out_acc.length) return ConverterResult.FINISHED;
            return ConverterResult.CONVERTED;
        }

        public static uint8[] decompress_all (uint8[] src, ZlibCompressorFormat fmt = ZlibCompressorFormat.ZLIB,
                                              int max_output_bytes = DEFAULT_MAX_DECOMPRESSED_BYTES) throws IOError {
            if (max_output_bytes <= 0)
                throw new IOError.INVALID_ARGUMENT ("Invalid decompressed output limit");
            int pos = 0;
            if (fmt == ZlibCompressorFormat.ZLIB) {
                if (src.length < 2) throw new IOError.INVALID_DATA ("Truncated zlib header");
                uint8 cmf = src[0];
                uint8 flg = src[1];
                if ((cmf & 0x0F) != 8) throw new IOError.INVALID_DATA ("Unsupported zlib compression method");
                if ((((int) cmf << 8) | (int) flg) % 31 != 0) throw new IOError.INVALID_DATA ("Invalid zlib header checksum");
                pos = 2;
                if ((flg & 0x20) != 0) {
                    if (src.length < 6) throw new IOError.INVALID_DATA ("Truncated zlib dict");
                    pos = 6;
                }
            } else if (fmt == ZlibCompressorFormat.GZIP) {
                if (src.length < 10 || src[0] != 0x1F || src[1] != 0x8B || src[2] != 8) {
                    throw new IOError.INVALID_DATA ("Invalid gzip header");
                }
                uint8 flg = src[3];
                pos = 10;
                if ((flg & 0x04) != 0) {
                    if (pos + 2 > src.length) throw new IOError.INVALID_DATA ("Truncated gzip FEXTRA");
                    int xlen = (int) src[pos] | ((int) src[pos + 1] << 8);
                    pos += 2 + xlen;
                }
                if ((flg & 0x08) != 0) {
                    while (pos < src.length && src[pos] != 0) pos++;
                    pos++;
                }
                if ((flg & 0x10) != 0) {
                    while (pos < src.length && src[pos] != 0) pos++;
                    pos++;
                }
                if ((flg & 0x02) != 0) pos += 2;
                if (pos > src.length) throw new IOError.INVALID_DATA ("Truncated gzip header");
            }
            return inflate_raw (src, pos, max_output_bytes);
        }

        private static uint8[] inflate_raw (uint8[] src, int start_byte, int max_output_bytes) throws IOError {
            int bit_pos = start_byte * 8;
            int total_bits = src.length * 8;
            int out_cap = (src.length < 256) ? src.length : 256;
            if (out_cap > max_output_bytes) out_cap = max_output_bytes;
            if (out_cap == 0) out_cap = 1;
            var out_buf = new uint8[out_cap];
            int out_len = 0;

            int[] cl_order = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
            int[] len_base = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
            int[] len_ext = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
            int[] dist_base = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };
            int[] dist_ext = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };

            while (true) {
                int bfinal = read_bits (src, ref bit_pos, total_bits, 1);
                int btype = read_bits (src, ref bit_pos, total_bits, 2);
                if (btype == 0) {
                    int byte_p = (bit_pos + 7) >> 3;
                    if (byte_p + 4 > src.length) throw new IOError.INVALID_DATA ("Truncated stored block");
                    int blen = (int) src[byte_p] | ((int) src[byte_p + 1] << 8);
                    int nlen = (int) src[byte_p + 2] | ((int) src[byte_p + 3] << 8);
                    if ((blen ^ 0xFFFF) != nlen) throw new IOError.INVALID_DATA ("Invalid stored block length");
                    byte_p += 4;
                    if (byte_p + blen > src.length) throw new IOError.INVALID_DATA ("Truncated stored data");
                    int64 required64 = (int64) out_len + (int64) blen;
                    if (required64 > max_output_bytes)
                        throw new IOError.INVALID_DATA ("Decompressed data exceeds size limit");
                    int required = (int) required64;
                    if (required > out_cap) {
                        while (out_cap < required) {
                            out_cap = (out_cap > max_output_bytes / 2) ? max_output_bytes : out_cap * 2;
                        }
                        var nb = new uint8[out_cap];
                        if (out_len > 0) Memory.copy (Sys.byte_arr_addr (nb), Sys.byte_arr_addr (out_buf), (size_t) out_len);
                        out_buf = nb;
                    }
                    if (blen > 0) {
                        Memory.copy (Sys.byte_arr_addr (out_buf) + out_len, Sys.byte_arr_addr (src) + byte_p, (size_t) blen);
                        out_len += blen;
                    }
                    bit_pos = (byte_p + blen) * 8;
                } else if (btype == 1 || btype == 2) {
                    int[] lit_lens;
                    int[] dist_lens;
                    if (btype == 1) {
                        lit_lens = new int[288];
                        for (int i = 0; i <= 143; i++) lit_lens[i] = 8;
                        for (int i = 144; i <= 255; i++) lit_lens[i] = 9;
                        for (int i = 256; i <= 279; i++) lit_lens[i] = 7;
                        for (int i = 280; i <= 287; i++) lit_lens[i] = 8;
                        dist_lens = new int[32];
                        for (int i = 0; i < 32; i++) dist_lens[i] = 5;
                    } else {
                        int hlit = read_bits (src, ref bit_pos, total_bits, 5) + 257;
                        int hdist = read_bits (src, ref bit_pos, total_bits, 5) + 1;
                        int hclen = read_bits (src, ref bit_pos, total_bits, 4) + 4;
                        var cl_lens = new int[19];
                        for (int i = 0; i < hclen; i++) {
                            cl_lens[cl_order[i]] = read_bits (src, ref bit_pos, total_bits, 3);
                        }
                        var cl_counts = new int[16];
                        var cl_syms = new int[19];
                        build_huff (cl_lens, 19, cl_counts, cl_syms);

                        var all_lens = new int[hlit + hdist];
                        int idx = 0;
                        while (idx < hlit + hdist) {
                            int sym = decode_sym (src, ref bit_pos, total_bits, cl_counts, cl_syms);
                            if (sym < 16) {
                                all_lens[idx++] = sym;
                            } else if (sym == 16) {
                                if (idx == 0) throw new IOError.INVALID_DATA ("Invalid repeat code");
                                int rep = read_bits (src, ref bit_pos, total_bits, 2) + 3;
                                int prev = all_lens[idx - 1];
                                for (int k = 0; k < rep && idx < hlit + hdist; k++) all_lens[idx++] = prev;
                            } else if (sym == 17) {
                                int rep = read_bits (src, ref bit_pos, total_bits, 3) + 3;
                                for (int k = 0; k < rep && idx < hlit + hdist; k++) all_lens[idx++] = 0;
                            } else {
                                int rep = read_bits (src, ref bit_pos, total_bits, 7) + 11;
                                for (int k = 0; k < rep && idx < hlit + hdist; k++) all_lens[idx++] = 0;
                            }
                        }
                        lit_lens = new int[hlit];
                        for (int i = 0; i < hlit; i++) lit_lens[i] = all_lens[i];
                        dist_lens = new int[hdist];
                        for (int i = 0; i < hdist; i++) dist_lens[i] = all_lens[hlit + i];
                    }

                    var lit_counts = new int[16];
                    var lit_syms = new int[lit_lens.length];
                    build_huff (lit_lens, lit_lens.length, lit_counts, lit_syms);

                    var dist_counts = new int[16];
                    var dist_syms = new int[dist_lens.length];
                    build_huff (dist_lens, dist_lens.length, dist_counts, dist_syms);

                    while (true) {
                        int sym = decode_sym (src, ref bit_pos, total_bits, lit_counts, lit_syms);
                        if (sym < 256) {
                            if (out_len >= max_output_bytes)
                                throw new IOError.INVALID_DATA ("Decompressed data exceeds size limit");
                            if (out_len >= out_cap) {
                                out_cap = (out_cap > max_output_bytes / 2) ? max_output_bytes : out_cap * 2;
                                var nb = new uint8[out_cap];
                                Memory.copy (Sys.byte_arr_addr (nb), Sys.byte_arr_addr (out_buf), (size_t) out_len);
                                out_buf = nb;
                            }
                            out_buf[out_len++] = (uint8) sym;
                        } else if (sym == 256) {
                            break;
                        } else {
                            int lidx = sym - 257;
                            if (lidx < 0 || lidx >= 29) throw new IOError.INVALID_DATA ("Invalid length symbol");
                            int match_len = len_base[lidx] + read_bits (src, ref bit_pos, total_bits, len_ext[lidx]);
                            int dsym = decode_sym (src, ref bit_pos, total_bits, dist_counts, dist_syms);
                            if (dsym < 0 || dsym >= 30) throw new IOError.INVALID_DATA ("Invalid distance symbol");
                            int dist = dist_base[dsym] + read_bits (src, ref bit_pos, total_bits, dist_ext[dsym]);
                            if (dist > out_len) throw new IOError.INVALID_DATA ("Distance exceeds output");
                            int64 required64 = (int64) out_len + (int64) match_len;
                            if (required64 > max_output_bytes)
                                throw new IOError.INVALID_DATA ("Decompressed data exceeds size limit");
                            int required = (int) required64;
                            if (required > out_cap) {
                                while (out_cap < required) {
                                    out_cap = (out_cap > max_output_bytes / 2) ? max_output_bytes : out_cap * 2;
                                }
                                var nb = new uint8[out_cap];
                                Memory.copy (Sys.byte_arr_addr (nb), Sys.byte_arr_addr (out_buf), (size_t) out_len);
                                out_buf = nb;
                            }
                            for (int k = 0; k < match_len; k++) {
                                out_buf[out_len] = out_buf[out_len - dist];
                                out_len++;
                            }
                        }
                    }
                } else {
                    throw new IOError.INVALID_DATA ("Invalid deflate block type");
                }
                if (bfinal != 0) break;
            }
            var final_out = new uint8[out_len];
            if (out_len > 0) Memory.copy (Sys.byte_arr_addr (final_out), Sys.byte_arr_addr (out_buf), (size_t) out_len);
            return final_out;
        }

        private static int read_bits (uint8[] src, ref int bit_pos, int total_bits, int n) throws IOError {
            if (n == 0) return 0;
            if (bit_pos + n > total_bits) throw new IOError.INVALID_DATA ("Unexpected end of deflate stream");
            int val = 0;
            for (int i = 0; i < n; i++) {
                int bp = bit_pos + i;
                int b = (src[bp >> 3] >> (bp & 7)) & 1;
                val |= (b << i);
            }
            bit_pos += n;
            return val;
        }

        private static void build_huff (int[] lens, int n, int[] counts, int[] syms) {
            for (int i = 0; i < 16; i++) counts[i] = 0;
            for (int i = 0; i < n; i++) {
                if (lens[i] > 0 && lens[i] < 16) counts[lens[i]]++;
            }
            var offs = new int[16];
            int acc = 0;
            for (int len = 1; len < 16; len++) {
                offs[len] = acc;
                acc += counts[len];
            }
            for (int i = 0; i < n; i++) {
                if (lens[i] > 0 && lens[i] < 16) {
                    syms[offs[lens[i]]++] = i;
                }
            }
        }

        private static int decode_sym (uint8[] src, ref int bit_pos, int total_bits, int[] counts, int[] syms) throws IOError {
            int code = 0;
            int first = 0;
            int index = 0;
            for (int len = 1; len < 16; len++) {
                if (bit_pos >= total_bits) throw new IOError.INVALID_DATA ("Unexpected end of Huffman stream");
                int b = (src[bit_pos >> 3] >> (bit_pos & 7)) & 1;
                bit_pos++;
                code |= b;
                int count = counts[len];
                if (code - count < first) {
                    return syms[index + (code - first)];
                }
                index += count;
                first += count;
                first <<= 1;
                code <<= 1;
            }
            throw new IOError.INVALID_DATA ("Invalid Huffman code");
        }
    }
}
