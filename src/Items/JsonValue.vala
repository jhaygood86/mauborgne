/**
 * A JSON value that is written back exactly as it was read. Mauborgne keeps other apps' items without
 * understanding all of them, so numbers and strings keep their original spelling (json-glib would
 * rewrite numbers, and cannot hold a string containing U+0000).
 */
public errordomain JsonValueError {
    /** Not JSON. The message never quotes the document, which holds secrets. */
    INVALID
}

public class JsonValue : Object {

    public enum Kind { OBJECT, ARRAY, STRING, NUMBER, LITERAL }

    public class Member : Object {
        /** The name as written, with its quotes. */
        public string raw_name;
        public string name;
        public JsonValue value;
    }

    private const int MAX_DEPTH = 128;

    public Kind kind { get; private set; }

    /** The source text of a string (with quotes), number or literal. */
    private string raw = "";

    private Gee.ArrayList<Member> members = new Gee.ArrayList<Member> ();
    public Gee.ArrayList<JsonValue> elements = new Gee.ArrayList<JsonValue> ();

    private JsonValue (Kind kind, string raw = "") {
        this.kind = kind;
        this.raw = raw;
    }

    public JsonValue.object () {
        this.kind = Kind.OBJECT;
    }

    public JsonValue.array () {
        this.kind = Kind.ARRAY;
    }

    public JsonValue.from_string (string text) {
        this.kind = Kind.STRING;
        this.raw = quote (text);
    }

    public JsonValue.from_int (int64 number) {
        this.kind = Kind.NUMBER;
        this.raw = number.to_string ();
    }

    public JsonValue.from_bool (bool value) {
        this.kind = Kind.LITERAL;
        this.raw = value ? "true" : "false";
    }

    // ---- reading ---------------------------------------------------------------------------

    public Gee.List<Member> get_members () {
        return members.read_only_view;
    }

    /** The member's value; the last one wins if a name is repeated. */
    public new JsonValue? get (string name) {
        for (int i = members.size - 1; i >= 0; i--) {
            if (members[i].name == name) {
                return members[i].value;
            }
        }

        return null;
    }

    /** The text of a string value, or null for anything else. */
    public string? text () {
        return kind == Kind.STRING ? decode (raw) : null;
    }

    public string? member_text (string name) {
        var value = get (name);

        return value != null ? value.text () : null;
    }

    /** A whole number that fits in 64 bits, or null. */
    public bool get_int (out int64 number) {
        int64 parsed = 0;
        var whole = kind == Kind.NUMBER && int64.try_parse (raw, out parsed);
        number = parsed;

        return whole;
    }

    public int64 member_int (string name, int64 fallback = 0) {
        var value = get (name);
        int64 number = 0;

        if (value == null || !value.get_int (out number)) {
            return fallback;
        }

        return number;
    }

    // ---- changing --------------------------------------------------------------------------

    /** Replaces the member in place, or appends it. */
    public new void set (string name, JsonValue value) {
        foreach (var member in members) {
            if (member.name == name) {
                member.value = value;
                return;
            }
        }

        var member = new Member ();
        member.name = name;
        member.raw_name = quote (name);
        member.value = value;
        members.add (member);
    }

    public void remove (string name) {
        for (int i = members.size - 1; i >= 0; i--) {
            if (members[i].name == name) {
                members.remove_at (i);
            }
        }
    }

    public JsonValue copy () {
        var result = new JsonValue (kind, raw);

        foreach (var member in members) {
            var copied = new Member ();
            copied.name = member.name;
            copied.raw_name = member.raw_name;
            copied.value = member.value.copy ();
            result.members.add (copied);
        }

        foreach (var element in elements) {
            result.elements.add (element.copy ());
        }

        return result;
    }

    /** Same data: member order and the way a string is escaped do not matter. */
    public bool equals (JsonValue other) {
        if (kind != other.kind) {
            return false;
        }

        switch (kind) {
            case Kind.OBJECT:
                if (members.size != other.members.size) {
                    return false;
                }

                foreach (var member in members) {
                    var theirs = other.get (member.name);

                    if (theirs == null || !get (member.name).equals (theirs)) {
                        return false;
                    }
                }

                return true;
            case Kind.ARRAY:
                if (elements.size != other.elements.size) {
                    return false;
                }

                for (int i = 0; i < elements.size; i++) {
                    if (!elements[i].equals (other.elements[i])) {
                        return false;
                    }
                }

                return true;
            case Kind.STRING:
                return raw == other.raw || decode (raw) == decode (other.raw);
            default:
                return raw == other.raw;
        }
    }

    // ---- writing ---------------------------------------------------------------------------

    public string to_json () {
        var builder = new StringBuilder ();
        write (builder);

        return builder.str;
    }

    private void write (StringBuilder builder) {
        switch (kind) {
            case Kind.OBJECT:
                builder.append_c ('{');

                for (int i = 0; i < members.size; i++) {
                    if (i > 0) {
                        builder.append_c (',');
                    }

                    builder.append (members[i].raw_name);
                    builder.append_c (':');
                    members[i].value.write (builder);
                }

                builder.append_c ('}');
                break;
            case Kind.ARRAY:
                builder.append_c ('[');

                for (int i = 0; i < elements.size; i++) {
                    if (i > 0) {
                        builder.append_c (',');
                    }

                    elements[i].write (builder);
                }

                builder.append_c (']');
                break;
            default:
                builder.append (raw);
                break;
        }
    }

    public static string quote (string text) {
        var builder = new StringBuilder ("\"");
        unichar c;

        for (int i = 0; text.get_next_char (ref i, out c);) {
            switch (c) {
                case '"': builder.append ("\\\""); break;
                case '\\': builder.append ("\\\\"); break;
                case '\n': builder.append ("\\n"); break;
                case '\r': builder.append ("\\r"); break;
                case '\t': builder.append ("\\t"); break;
                default:
                    if (c < 0x20) {
                        builder.append_printf ("\\u%04x", (uint) c);
                    } else {
                        builder.append_unichar (c);
                    }
                    break;
            }
        }

        builder.append_c ('"');

        return builder.str;
    }

    /**
     * The text of an already validated string literal. A U+0000 (or a lone surrogate), which a Vala
     * string cannot hold, stays as its escape.
     */
    private static string decode (string literal) {
        var builder = new StringBuilder ();
        var end = literal.length - 1;

        for (int i = 1; i < end; i++) {
            char c = literal[i];

            if (c != '\\') {
                builder.append_c (c);
                continue;
            }

            c = literal[++i];

            switch (c) {
                case 'b': builder.append_c ('\b'); break;
                case 'f': builder.append_c ('\f'); break;
                case 'n': builder.append_c ('\n'); break;
                case 'r': builder.append_c ('\r'); break;
                case 't': builder.append_c ('\t'); break;
                case 'u':
                    uint code = hex4 (literal, i + 1);
                    i += 4;

                    if (code >= 0xD800 && code < 0xDC00 && i + 6 < end && literal[i + 1] == '\\' && literal[i + 2] == 'u') {
                        uint low = hex4 (literal, i + 3);

                        if (low >= 0xDC00 && low < 0xE000) {
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                            i += 6;
                        }
                    }

                    if (code == 0 || (code >= 0xD800 && code < 0xE000)) {
                        builder.append_printf ("\\u%04x", code);
                    } else {
                        builder.append_unichar ((unichar) code);
                    }
                    break;
                default:
                    builder.append_c (c);
                    break;
            }
        }

        return builder.str;
    }

    private static uint hex4 (string text, int at) {
        uint value = 0;

        for (int i = at; i < at + 4; i++) {
            value = value * 16 + (uint) text[i].xdigit_value ();
        }

        return value;
    }

    // ---- parsing ---------------------------------------------------------------------------

    public static JsonValue parse (string document) throws JsonValueError {
        if (!document.validate ()) {
            throw new JsonValueError.INVALID ("Not UTF-8");
        }

        var parser = new Parser (document);
        var value = parser.value (0);
        parser.skip_space ();

        if (!parser.at_end ()) {
            throw new JsonValueError.INVALID ("Data after the document");
        }

        return value;
    }

    [Compact (opaque = true)]
    private class Parser {
        private unowned string text;
        private int length;
        private int at = 0;

        public Parser (string text) {
            this.text = text;
            this.length = text.length;
        }

        public bool at_end () {
            return at >= length;
        }

        private char peek () {
            return at < length ? text[at] : '\0';
        }

        public void skip_space () {
            while (at < length && (text[at] == ' ' || text[at] == '\t' || text[at] == '\n' || text[at] == '\r')) {
                at++;
            }
        }

        private void expect (char c) throws JsonValueError {
            if (peek () != c) {
                throw new JsonValueError.INVALID ("Unexpected character at byte %d", at);
            }

            at++;
        }

        private string slice (int from) {
            return text.substring (from, at - from);
        }

        public JsonValue value (int depth) throws JsonValueError {
            if (depth > MAX_DEPTH) {
                throw new JsonValueError.INVALID ("Nested too deeply");
            }

            skip_space ();

            switch (peek ()) {
                case '{': return object (depth);
                case '[': return array (depth);
                case '"': return new JsonValue (Kind.STRING, string_literal ());
                case 't': return literal ("true");
                case 'f': return literal ("false");
                case 'n': return literal ("null");
                default: return number ();
            }
        }

        private JsonValue object (int depth) throws JsonValueError {
            var result = new JsonValue.object ();
            expect ('{');
            skip_space ();

            if (peek () == '}') {
                at++;
                return result;
            }

            while (true) {
                skip_space ();
                var member = new Member ();
                member.raw_name = string_literal ();
                member.name = decode (member.raw_name);
                skip_space ();
                expect (':');
                member.value = value (depth + 1);
                result.members.add (member);
                skip_space ();

                if (peek () != ',') {
                    break;
                }

                at++;
            }

            expect ('}');

            return result;
        }

        private JsonValue array (int depth) throws JsonValueError {
            var result = new JsonValue.array ();
            expect ('[');
            skip_space ();

            if (peek () == ']') {
                at++;
                return result;
            }

            while (true) {
                result.elements.add (value (depth + 1));
                skip_space ();

                if (peek () != ',') {
                    break;
                }

                at++;
            }

            expect (']');

            return result;
        }

        private string string_literal () throws JsonValueError {
            var start = at;
            expect ('"');

            while (true) {
                if (at >= length || (uint8) text[at] < 0x20) {
                    throw new JsonValueError.INVALID ("Unterminated string at byte %d", start);
                }

                char c = text[at++];

                if (c == '"') {
                    break;
                }

                if (c != '\\') {
                    continue;
                }

                char escape = peek ();
                at++;

                if (escape == 'u') {
                    for (int i = 0; i < 4; i++, at++) {
                        if (!peek ().isxdigit ()) {
                            throw new JsonValueError.INVALID ("Bad escape at byte %d", at);
                        }
                    }
                } else if ("\"\\/bfnrt".index_of_char (escape) < 0 || escape == '\0') {
                    throw new JsonValueError.INVALID ("Bad escape at byte %d", at);
                }
            }

            return slice (start);
        }

        private JsonValue literal (string word) throws JsonValueError {
            for (int i = 0; i < word.length; i++) {
                expect (word[i]);
            }

            return new JsonValue (Kind.LITERAL, word);
        }

        private void digits () throws JsonValueError {
            if (!peek ().isdigit ()) {
                throw new JsonValueError.INVALID ("Unexpected character at byte %d", at);
            }

            while (peek ().isdigit ()) {
                at++;
            }
        }

        private JsonValue number () throws JsonValueError {
            var start = at;

            if (peek () == '-') {
                at++;
            }

            if (peek () == '0') {
                at++;
            } else {
                digits ();
            }

            if (peek () == '.') {
                at++;
                digits ();
            }

            if (peek () == 'e' || peek () == 'E') {
                at++;

                if (peek () == '+' || peek () == '-') {
                    at++;
                }

                digits ();
            }

            return new JsonValue (Kind.NUMBER, slice (start));
        }
    }
}
