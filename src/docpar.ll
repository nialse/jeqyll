; Parallel processing of a large mapped file holding several JSON
; documents, for three whole-file shapes over documents whose top level
; carries a "statuses" array (j_docpar_enable, set from the program text
; by the caller in cli.ll):
;
;   kind 1  .statuses | length
;   kind 2  -c .            (identity, compact output)
;   kind 3  .statuses | group_by(.user.lang) |
;             map({lang: .[0].user.lang, n: length})
;
; j_docpar_try (called by the mapped-file reader in input.ll at a value
; boundary) first finds candidate document boundaries with a vectorised
; scan for a closing brace at the start of a line. The candidates only
; propose segments: the segments must partition the file (whitespace
; only between them) and each worker then checks its whole segment
; before anything is committed - kind 1 walks the top-level object and
; the statuses array, validating every member value and element with
; the runtime skipper plus a control-byte scan the skipper is lax
; about; kind 2 reformats the segment with j_reformat; kind 3 parses
; the segment with the serial projection plan (j_docpar_set_plan) and
; reads .user.lang off the projected values. So any doubt - a shape
; the shortcuts do not cover, a segment that is not exactly one value,
; a worker failure - discards the attempt and the serial reader runs
; exactly as it would have without this module. On success the
; per-document results are cached in the reading process and served
; one by one as the reader walks the documents.
;
; Eligibility is gated on input size (j_docpar_try): only mappings of
; at least 64 MiB (67108864 bytes) attempt this path. The boundary
; scan and worker forks are not amortised on smaller inputs - the
; official single-document timeline (~25 MiB) regressed with them -
; while the ~251 MiB multi-document fixture gains about 1.6-1.9x.
; 64 MiB sits with margin between the two: about 2.5x the official
; size and about a quarter of the large fixture.
;
; Workers are forked in the manner of pipeline.ll, close the standard
; streams and _exit; errors they meet only set the shared fail flag.
; No threads are used anywhere.

%V = type { i32, i32, double, i64, i64, ptr, ptr }
%PD = type { i32, i32, ptr, i64 }

declare i64 @mmap(i64, i64, i32, i32, i32, i64)
declare i32 @munmap(i64, i64)
declare i32 @fork()
declare i32 @waitpid(i32, ptr, i32)
declare i32 @close(i32)
declare i32 @nanosleep(ptr, ptr)
declare i32 @llvm.cttz.i32(i32, i1)
declare i32 @llvm.ctpop.i32(i32)
declare void @_exit(i32) noreturn
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare i1 @j_pipeline_is_worker()
declare i32 @j_pipeline_cpu_count()
declare i32 @j_pipeline_override()
declare ptr @j_alloc_permanent(i64)
declare ptr @j_parse(ptr, i64, ptr)
declare ptr @j_parse_project(ptr, i64, ptr, ptr)
declare i64 @j_reformat(ptr, i64, i64, ptr, i32)
declare ptr @j_compile(ptr, i64)
declare ptr @j_project_plan(ptr, ptr, i64, i32)
declare ptr @j_num(double)
declare ptr @j_str(ptr, i64)
declare ptr @j_null()
declare ptr @j_array()
declare void @j_push(ptr, ptr)
declare ptr @j_object()
declare void @j_put(ptr, ptr, ptr)
declare ptr @j_get(ptr, ptr)
declare ptr @j_at(ptr, i64)

@j_error = external global ptr

; The combined value of a handled kind 1 or 3 document, for cli.ll.
@j_input_docpar_value = global ptr null
; 0 off, 1 count, 2 identity compact, 3 group-by count.
@dp_mode = internal global i32 0
; The mapping this process has already attempted, so a multi-document file
; is not rescanned at every value.
@dp_tried_base = internal global ptr null
@dp_tried_size = internal global i64 0
; Shared state, mapped before the fork and inherited by the workers.
@dp_control = internal global ptr null
@dp_control_size = internal global i64 0
@dp_buffers = internal global ptr null
@dp_buffers_size = internal global i64 0
@dp_nslots = internal global i64 0
@dp_slotcap = internal global i64 0
@dp_target = internal global i64 0
@dp_pids = internal global [32 x i32] zeroinitializer
; Worker-side state (each forked worker owns its copy after the fork).
@dp_data = internal global ptr null
@dp_size = internal global i64 0
@dp_plan = internal global ptr null
@dp_maxdepth = internal global i64 0
@dp_rangemax = internal global i64 0
@dp_starts = internal global ptr null
@dp_ends = internal global ptr null
@dp_bn = internal global i64 0
@dp_bcap = internal global i64 0
@dp_wcur = internal global i64 0
@dp_windex = internal global i64 0
; Whole-file document results cache (see dp_try_inner): parallel doc
; segments, their per-kind results, and the next document to serve.
@dpv_count = internal global i64 0
@dpv_base = internal global ptr null
@dpv_size = internal global i64 0
@dpv_starts = internal global ptr null
@dpv_ends = internal global ptr null
@dpv_cur = internal global i64 0
@dpv_ndocs = internal global i64 0
@dpv_nworkers = internal global i64 0
@dpv_counts = internal global ptr null
@dpv_linesarr = internal global ptr null
@dpv_values = internal global ptr null
@dpv_walk_count = internal global i64 0
@dp_docplan = internal global ptr null
@dp_wend = internal global i64 0
; Worker kind-3 accumulators: distinct key bytes in a permanent blob with
; parallel offset/length/count arrays (integers and copied bytes only, so
; nothing here can be moved by the collector while elements are parsed).
@dp_blob = internal global ptr null
@dp_blobcap = internal global i64 0
@dp_bloblen = internal global i64 0
@dp_eoff = internal global ptr null
@dp_elen = internal global ptr null
@dp_ecnt = internal global ptr null
@dp_ecap = internal global i64 0
@dp_ndist = internal global i64 0
@dp_hasnull = internal global i1 false
@dp_nullcount = internal global i64 0
; Parent kind-3 merge state.
@dp_mkeys = internal global ptr null
@dp_mlens = internal global ptr null
@dp_mcounts = internal global ptr null
@dp_mcap = internal global i64 0
@dp_mn = internal global i64 0
@dp_mhasnull = internal global i1 false
@dp_mnullcount = internal global i64 0
@dp_blocked = internal global i1 false
@dp_lines = internal global i64 0
@dp_prefix_lines = internal global i64 0
@j_parse_newline = external global i1
@j_input_docpar_lines = external global i64
@j_gc_threshold = external global i64

@dp_pat_count = private constant [16 x i8] c".statuses|length"
@dp_pat_group = private constant [66 x i8] c".statuses|group_by(.user.lang)|map({lang:.[0].user.lang,n:length})"
@dp_prefix = private constant [13 x i8] c"{\22statuses\22:["
@dp_suffix = private constant [2 x i8] c"]}"
@dp_langprog = private constant [10 x i8] c".user.lang"
@dp_key_statuses = private constant [8 x i8] c"statuses"
@dp_key_user = private constant [4 x i8] c"user"
@dp_key_lang = private constant [4 x i8] c"lang"
@dp_key_n = private constant [1 x i8] c"n"
@dp_plan_none = internal constant %PD { i32 0, i32 0, ptr null, i64 0 }
@dp_nullstr = private constant [4 x i8] c"null"

; --------------------------------------------------------------- enabling

define void @j_docpar_enable(i32 %kind) {
  store i32 %kind, ptr @dp_mode
  ret void
}

; The serial projection plan for the program (set by cli.ll), used by
; kind 3 workers to parse each document exactly as the serial reader
; would project it.
define void @j_docpar_set_plan(ptr %plan) {
  store ptr %plan, ptr @dp_docplan
  ret void
}

define internal i64 @dp_ws_scalar(ptr %data, i64 %size, i64 %pos) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %next, %nextb ]
  %inside = icmp ult i64 %i, %size
  br i1 %inside, label %byte, label %done
byte:
  %p = getelementptr i8, ptr %data, i64 %i
  %c = load i8, ptr %p
  %issp = icmp eq i8 %c, 32
  %istab = icmp eq i8 %c, 9
  %isnl = icmp eq i8 %c, 10
  %iscr = icmp eq i8 %c, 13
  %w1 = or i1 %issp, %istab
  %w2 = or i1 %isnl, %iscr
  %ws = or i1 %w1, %w2
  br i1 %ws, label %advance, label %done
advance:
  %isnl9 = icmp eq i8 %c, 10
  br i1 %isnl9, label %countnl, label %nextb
countnl:
  %lc = load i64, ptr @dp_lines
  %lc1 = add i64 %lc, 1
  store i64 %lc1, ptr @dp_lines
  br label %nextb
nextb:
  %next = add i64 %i, 1
  br label %loop
done:
  %r = phi i64 [ %i, %loop ], [ %i, %byte ]
  ret i64 %r
}

; Whether %src[0,%len) is the pattern %pat[0,%plen) up to whitespace in
; %src between tokens. String literal bytes in %src must match the pattern
; literally, escapes included.
define internal i1 @dp_match(ptr %src, i64 %len, ptr %pat, i64 %plen) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %plainadv ], [ %inext2, %strdone ]
  %j = phi i64 [ 0, %entry ], [ %jnext, %plainadv ], [ %jnext2, %strdone ]
  %i2 = call i64 @dp_ws(ptr %src, i64 %len, i64 %i)
  %pend = icmp uge i64 %j, %plen
  br i1 %pend, label %tailcheck, label %tokcheck
tailcheck:
  %i3 = call i64 @dp_ws(ptr %src, i64 %len, i64 %i2)
  %eof = icmp eq i64 %i3, %len
  ret i1 %eof
tokcheck:
  %in2 = icmp ult i64 %i2, %len
  br i1 %in2, label %tokbyte, label %no
tokbyte:
  %pp = getelementptr i8, ptr %pat, i64 %j
  %pc = load i8, ptr %pp
  %sp = getelementptr i8, ptr %src, i64 %i2
  %sc = load i8, ptr %sp
  %quote = icmp eq i8 %pc, 34
  br i1 %quote, label %openquote, label %plain
plain:
  %eq = icmp eq i8 %sc, %pc
  br i1 %eq, label %plainadv, label %no
plainadv:
  %inext = add i64 %i2, 1
  %jnext = add i64 %j, 1
  br label %loop
openquote:
  %srcq = icmp eq i8 %sc, 34
  br i1 %srcq, label %strstart, label %no
strstart:
  %qi = add i64 %i2, 1
  %qj = add i64 %j, 1
  br label %strloop
strloop:
  %si = phi i64 [ %qi, %strstart ], [ %sinext, %stradv ]
  %sj = phi i64 [ %qj, %strstart ], [ %sjnext, %stradv ]
  %siin = icmp ult i64 %si, %len
  br i1 %siin, label %strbyte, label %no
strbyte:
  %sjin = icmp ult i64 %sj, %plen
  br i1 %sjin, label %strpat, label %no
strpat:
  %spa = getelementptr i8, ptr %pat, i64 %sj
  %sca = load i8, ptr %spa
  %scpa = getelementptr i8, ptr %src, i64 %si
  %sba = load i8, ptr %scpa
  %sclose = icmp eq i8 %sca, 34
  br i1 %sclose, label %strcltest, label %strsame
strcltest:
  %sbeq = icmp eq i8 %sba, 34
  br i1 %sbeq, label %strdone, label %no
strdone:
  %inext2 = add i64 %si, 1
  %jnext2 = add i64 %sj, 1
  br label %loop
strsame:
  %seq2 = icmp eq i8 %sba, %sca
  br i1 %seq2, label %stradv, label %no
stradv:
  %sinext = add i64 %si, 1
  %sjnext = add i64 %sj, 1
  br label %strloop
no:
  ret i1 false
}

define i1 @j_docpar_match_count(ptr %src, i64 %len) {
  %r = call i1 @dp_match(ptr %src, i64 %len, ptr @dp_pat_count, i64 16)
  ret i1 %r
}

define i1 @j_docpar_match_group(ptr %src, i64 %len) {
  %r = call i1 @dp_match(ptr %src, i64 %len, ptr @dp_pat_group, i64 66)
  ret i1 %r
}

; ---------------------------------------------------------------- scanning

; The hex digit value of %c, or -1.
define internal i32 @dp_hex(i8 %c) alwaysinline {
entry:
  %d = sub i8 %c, 48
  %isd = icmp ule i8 %d, 9
  %dd = zext i8 %d to i32
  %l = and i8 %c, 223
  %dl = sub i8 %l, 65
  %isl = icmp ule i8 %dl, 5
  %dlv = zext i8 %dl to i32
  %up = add i32 %dlv, 10
  %r1 = select i1 %isd, i32 %dd, i32 %up
  %lo = sub i8 %c, 97
  %islo = icmp ule i8 %lo, 5
  %lov = zext i8 %lo to i32
  %dnv = add i32 %lov, 10
  %r2 = select i1 %isl, i32 %dnv, i32 %r1
  %r = select i1 %islo, i32 %dnv, i32 %r2
  ret i32 %r
}

; Skips the string whose opening quote is just before %pos: returns the
; position after the closing quote, or -1 if malformed or unterminated.
; Escape spelling and control bytes are checked; contents are not decoded
; (the runtime parsers validate every element again).
define internal i64 @dp_skip_string_scalar(ptr %data, i64 %size, i64 %pos) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %inext, %advance ], [ %inexts, %escok ], [ %inextu, %escok2 ], [ %inextp, %escok12 ]
  %inside = icmp ult i64 %i, %size
  br i1 %inside, label %byte, label %bad
byte:
  %p = getelementptr i8, ptr %data, i64 %i
  %c = load i8, ptr %p
  %quote = icmp eq i8 %c, 34
  br i1 %quote, label %close, label %escapetest
close:
  %r = add i64 %i, 1
  ret i64 %r
escapetest:
  %bs = icmp eq i8 %c, 92
  br i1 %bs, label %escape, label %plain
escape:
  %e1 = add i64 %i, 1
  %einside = icmp ult i64 %e1, %size
  br i1 %einside, label %ebyte, label %bad
ebyte:
  %ep = getelementptr i8, ptr %data, i64 %e1
  %e = load i8, ptr %ep
  %u = icmp eq i8 %e, 117
  br i1 %u, label %unicode, label %simple
simple:
  %s1 = icmp eq i8 %e, 34
  %s2 = icmp eq i8 %e, 92
  %s3 = icmp eq i8 %e, 47
  %s4 = icmp eq i8 %e, 98
  %s5 = icmp eq i8 %e, 102
  %s6 = icmp eq i8 %e, 110
  %s7 = icmp eq i8 %e, 114
  %s8 = icmp eq i8 %e, 116
  %a1 = or i1 %s1, %s2
  %a2 = or i1 %s3, %s4
  %a3 = or i1 %s5, %s6
  %a4 = or i1 %s7, %s8
  %a12 = or i1 %a1, %a2
  %a34 = or i1 %a3, %a4
  %good = or i1 %a12, %a34
  br i1 %good, label %escok, label %bad
escok:
  %inexts = add i64 %i, 2
  br label %loop
unicode:
  %h1 = add i64 %i, 2
  %h2 = add i64 %i, 3
  %h3 = add i64 %i, 4
  %h4 = add i64 %i, 5
  %ok1 = icmp ult i64 %h1, %size
  %ok2 = icmp ult i64 %h2, %size
  %ok3 = icmp ult i64 %h3, %size
  %ok4 = icmp ult i64 %h4, %size
  %ok12 = and i1 %ok1, %ok2
  %ok34 = and i1 %ok3, %ok4
  %okall = and i1 %ok12, %ok34
  br i1 %okall, label %hexbody, label %bad
hexbody:
  %hp1 = getelementptr i8, ptr %data, i64 %h1
  %hb1 = load i8, ptr %hp1
  %hp2 = getelementptr i8, ptr %data, i64 %h2
  %hb2 = load i8, ptr %hp2
  %hp3 = getelementptr i8, ptr %data, i64 %h3
  %hb3 = load i8, ptr %hp3
  %hp4 = getelementptr i8, ptr %data, i64 %h4
  %hb4 = load i8, ptr %hp4
  %v1 = call i32 @dp_hex(i8 %hb1)
  %v2 = call i32 @dp_hex(i8 %hb2)
  %v3 = call i32 @dp_hex(i8 %hb3)
  %v4 = call i32 @dp_hex(i8 %hb4)
  %g1 = icmp sge i32 %v1, 0
  %g2 = icmp sge i32 %v2, 0
  %g3 = icmp sge i32 %v3, 0
  %g4 = icmp sge i32 %v4, 0
  %g12 = and i1 %g1, %g2
  %g34 = and i1 %g3, %g4
  %gall = and i1 %g12, %g34
  br i1 %gall, label %surrcheck, label %bad
surrcheck:
  %sh1 = shl i32 %v1, 12
  %sh2 = shl i32 %v2, 8
  %sh3 = shl i32 %v3, 4
  %sp1 = or i32 %sh1, %sh2
  %sp2 = or i32 %sp1, %sh3
  %code = or i32 %sp2, %v4
  %hd = sub i32 %code, 55296
  %high = icmp ult i32 %hd, 1024
  br i1 %high, label %paircheck, label %lowcheck
lowcheck:
  %ld = sub i32 %code, 56320
  %lone = icmp ult i32 %ld, 1024
  br i1 %lone, label %bad, label %escok2
escok2:
  %inextu = add i64 %i, 6
  br label %loop
paircheck:
  %pstop = add i64 %i, 12
  %pfits = icmp ule i64 %pstop, %size
  br i1 %pfits, label %pairbytes, label %bad
pairbytes:
  %i6 = add i64 %i, 6
  %p6p = getelementptr i8, ptr %data, i64 %i6
  %b6 = load i8, ptr %p6p
  %i7 = add i64 %i, 7
  %p7p = getelementptr i8, ptr %data, i64 %i7
  %b7 = load i8, ptr %p7p
  %b6ok = icmp eq i8 %b6, 92
  %b7ok = icmp eq i8 %b7, 117
  %pok = and i1 %b6ok, %b7ok
  br i1 %pok, label %pairhex, label %bad
pairhex:
  %i8 = add i64 %i, 8
  %q1p = getelementptr i8, ptr %data, i64 %i8
  %qb1 = load i8, ptr %q1p
  %i9 = add i64 %i, 9
  %q2p = getelementptr i8, ptr %data, i64 %i9
  %qb2 = load i8, ptr %q2p
  %i10 = add i64 %i, 10
  %q3p = getelementptr i8, ptr %data, i64 %i10
  %qb3 = load i8, ptr %q3p
  %i11 = add i64 %i, 11
  %q4p = getelementptr i8, ptr %data, i64 %i11
  %qb4 = load i8, ptr %q4p
  %w1 = call i32 @dp_hex(i8 %qb1)
  %w2 = call i32 @dp_hex(i8 %qb2)
  %w3 = call i32 @dp_hex(i8 %qb3)
  %w4 = call i32 @dp_hex(i8 %qb4)
  %wg1 = icmp sge i32 %w1, 0
  %wg2 = icmp sge i32 %w2, 0
  %wg3 = icmp sge i32 %w3, 0
  %wg4 = icmp sge i32 %w4, 0
  %wg12 = and i1 %wg1, %wg2
  %wg34 = and i1 %wg3, %wg4
  %wgall = and i1 %wg12, %wg34
  br i1 %wgall, label %paircode, label %bad
paircode:
  %tsh1 = shl i32 %w1, 12
  %tsh2 = shl i32 %w2, 8
  %tsh3 = shl i32 %w3, 4
  %tp1 = or i32 %tsh1, %tsh2
  %tp2 = or i32 %tp1, %tsh3
  %code2 = or i32 %tp2, %w4
  %ld2 = sub i32 %code2, 56320
  %lowok = icmp ult i32 %ld2, 1024
  br i1 %lowok, label %escok12, label %bad
escok12:
  %inextp = add i64 %i, 12
  br label %loop
plain:
  %ctl = icmp ult i8 %c, 32
  br i1 %ctl, label %bad, label %advance
advance:
  %inext = add i64 %i, 1
  br label %loop
bad:
  ret i64 -1
}

; Skips one value at %pos: the position after it, or -1. Bracket balance
; is counted loosely (strings are skipped exactly); separators inside
; containers are not checked here - the runtime parsers validate each
; element again. Sets @dp_maxdepth to the deepest container nesting seen
; inside the value (0 for scalars).
define internal i64 @dp_skip_value_scalar(ptr %data, i64 %size, i64 %pos) {
entry:
  store i64 0, ptr @dp_maxdepth
  %inside = icmp ult i64 %pos, %size
  br i1 %inside, label %first, label %bad
first:
  %p = getelementptr i8, ptr %data, i64 %pos
  %c = load i8, ptr %p
  %quote = icmp eq i8 %c, 34
  br i1 %quote, label %string, label %brace
string:
  %a1 = add i64 %pos, 1
  %e = call i64 @dp_skip_string(ptr %data, i64 %size, i64 %a1)
  ret i64 %e
brace:
  %openb = icmp eq i8 %c, 91
  %objb = icmp eq i8 %c, 123
  %isopen = or i1 %openb, %objb
  br i1 %isopen, label %container, label %tokenstart
container:
  store i64 1, ptr @dp_maxdepth
  %i1 = add i64 %pos, 1
  br label %loop
loop:
  %i = phi i64 [ %i1, %container ], [ %se, %strdone ], [ %inexto, %openh ], [ %inextc, %closeh ], [ %inexta, %advplain ], [ %inexta, %advcount ]
  %depth = phi i64 [ 1, %container ], [ %depth, %strdone ], [ %deptho, %openh ], [ %depthc, %closeh ], [ %depth, %advplain ], [ %depth, %advcount ]
  %maxd = phi i64 [ 1, %container ], [ %maxd, %strdone ], [ %maxo, %openh ], [ %maxd, %closeh ], [ %maxd, %advplain ], [ %maxd, %advcount ]
  %inside2 = icmp ult i64 %i, %size
  br i1 %inside2, label %cbyte, label %bad
cbyte:
  %cp = getelementptr i8, ptr %data, i64 %i
  %b = load i8, ptr %cp
  %q2 = icmp eq i8 %b, 34
  br i1 %q2, label %strh, label %struct
strh:
  %a2 = add i64 %i, 1
  %se = call i64 @dp_skip_string(ptr %data, i64 %size, i64 %a2)
  %sbad = icmp slt i64 %se, 0
  br i1 %sbad, label %bad, label %strdone
strdone:
  br label %loop
struct:
  %o1 = icmp eq i8 %b, 91
  %o2 = icmp eq i8 %b, 123
  %isopen2 = or i1 %o1, %o2
  br i1 %isopen2, label %openh, label %closetest
openh:
  %deptho = add i64 %depth, 1
  %bigger = icmp ugt i64 %deptho, %maxd
  %maxo = select i1 %bigger, i64 %deptho, i64 %maxd
  store i64 %maxo, ptr @dp_maxdepth
  %inexto = add i64 %i, 1
  br label %loop
closetest:
  %c1 = icmp eq i8 %b, 93
  %c2 = icmp eq i8 %b, 125
  %isclose = or i1 %c1, %c2
  br i1 %isclose, label %closeh, label %advh
closeh:
  %depthc = sub i64 %depth, 1
  %inextc = add i64 %i, 1
  %done0 = icmp eq i64 %depthc, 0
  br i1 %done0, label %finish, label %loop
finish:
  ret i64 %inextc
advh:
  %inexta = add i64 %i, 1
  %isnl2 = icmp eq i8 %b, 10
  br i1 %isnl2, label %advcount, label %advplain
advcount:
  %lc2 = load i64, ptr @dp_lines
  %lc3 = add i64 %lc2, 1
  store i64 %lc3, ptr @dp_lines
  br label %loop
advplain:
  br label %loop
tokenstart:
  %comma = icmp eq i8 %c, 44
  %closea = icmp eq i8 %c, 93
  %closeo = icmp eq i8 %c, 125
  %colon = icmp eq i8 %c, 58
  %t1 = or i1 %comma, %closea
  %t2 = or i1 %closeo, %colon
  %badstart = or i1 %t1, %t2
  br i1 %badstart, label %bad, label %token
token:
  %t1p = add i64 %pos, 1
  br label %tokloop
tokloop:
  %ti = phi i64 [ %t1p, %token ], [ %tinext, %tokadv ]
  %tinside = icmp ult i64 %ti, %size
  br i1 %tinside, label %tokbyte, label %tokend
tokbyte:
  %tp = getelementptr i8, ptr %data, i64 %ti
  %tb = load i8, ptr %tp
  %sp = icmp eq i8 %tb, 32
  %tab = icmp eq i8 %tb, 9
  %nl = icmp eq i8 %tb, 10
  %cr = icmp eq i8 %tb, 13
  %del1 = icmp eq i8 %tb, 44
  %dela = icmp eq i8 %tb, 93
  %delo = icmp eq i8 %tb, 125
  %w1 = or i1 %sp, %tab
  %w2 = or i1 %nl, %cr
  %w3 = or i1 %del1, %dela
  %w4 = or i1 %delo, %w2
  %stop1 = or i1 %w1, %w4
  %stop2 = or i1 %w3, %w4
  %stop = or i1 %stop1, %stop2
  br i1 %stop, label %tokend2, label %tokadv
tokadv:
  %tinext = add i64 %ti, 1
  br label %tokloop
tokend:
  %r1 = phi i64 [ %ti, %tokloop ]
  ret i64 %r1
tokend2:
  %r2 = phi i64 [ %ti, %tokbyte ]
  ret i64 %r2
bad:
  ret i64 -1
}


; ------------------------------------------------- vectorised scanning
; The producer (the reading process) finds element boundaries with these;
; 32 bytes at a time outside strings, with the scalar routines above for
; tails. Loads stay inside the mapped file's zero padding past its end
; (input.ll maps a page of zeros after the data), and a vector load is
; only made when 32 bytes remain before the size, so they never actually
; cross the size.

define internal i64 @dp_ws(ptr %data, i64 %size, i64 %pos) {
entry:
  %lines0 = load i64, ptr @dp_lines
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %inext, %advance ]
  %lines = phi i64 [ %lines0, %entry ], [ %linesfull, %advance ]
  %rem = sub i64 %size, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %tail
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %e32 = icmp eq <32 x i8> %v, <i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32>
  %e9 = icmp eq <32 x i8> %v, <i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9>
  %e10 = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %e13 = icmp eq <32 x i8> %v, <i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13>
  %w1 = or <32 x i1> %e32, %e9
  %w2 = or <32 x i1> %e10, %e13
  %wsv = or <32 x i1> %w1, %w2
  %bits = bitcast <32 x i1> %wsv to i32
  %lfbits = bitcast <32 x i1> %e10 to i32
  %all = icmp eq i32 %bits, -1
  br i1 %all, label %full, label %partial
full:
  %pc = call i32 @llvm.ctpop.i32(i32 %lfbits)
  %pc64 = zext i32 %pc to i64
  %linesfull = add i64 %lines, %pc64
  %inext = add i64 %i, 32
  br label %advance
partial:
  %nonws = xor i32 %bits, -1
  %idx32 = call i32 @llvm.cttz.i32(i32 %nonws, i1 true)
  %below = shl i32 1, %idx32
  %mask = sub i32 %below, 1
  %lfpart = and i32 %lfbits, %mask
  %pc2 = call i32 @llvm.ctpop.i32(i32 %lfpart)
  %pc264 = zext i32 %pc2 to i64
  %linespart = add i64 %lines, %pc264
  store i64 %linespart, ptr @dp_lines
  %idx = zext i32 %idx32 to i64
  %r = add i64 %i, %idx
  ret i64 %r
advance:
  br label %loop
tail:
  store i64 %lines, ptr @dp_lines
  %rt = call i64 @dp_ws_scalar(ptr %data, i64 %size, i64 %i)
  ret i64 %rt
}

; The escape at the backslash %at: the position after it, or -1.
define internal i64 @dp_escape_at(ptr %data, i64 %size, i64 %at) {
entry:
  %e1 = add i64 %at, 1
  %einside = icmp ult i64 %e1, %size
  br i1 %einside, label %ebyte, label %bad
ebyte:
  %ep = getelementptr i8, ptr %data, i64 %e1
  %e = load i8, ptr %ep
  %u = icmp eq i8 %e, 117
  br i1 %u, label %unicode, label %simple
simple:
  %s1 = icmp eq i8 %e, 34
  %s2 = icmp eq i8 %e, 92
  %s3 = icmp eq i8 %e, 47
  %s4 = icmp eq i8 %e, 98
  %s5 = icmp eq i8 %e, 102
  %s6 = icmp eq i8 %e, 110
  %s7 = icmp eq i8 %e, 114
  %s8 = icmp eq i8 %e, 116
  %a1 = or i1 %s1, %s2
  %a2 = or i1 %s3, %s4
  %a3 = or i1 %s5, %s6
  %a4 = or i1 %s7, %s8
  %a12 = or i1 %a1, %a2
  %a34 = or i1 %a3, %a4
  %good = or i1 %a12, %a34
  br i1 %good, label %ok2, label %bad
ok2:
  %r2 = add i64 %at, 2
  ret i64 %r2
unicode:
  %h1 = add i64 %at, 2
  %h2 = add i64 %at, 3
  %h3 = add i64 %at, 4
  %h4 = add i64 %at, 5
  %ok1 = icmp ult i64 %h1, %size
  %ok2b = icmp ult i64 %h2, %size
  %ok3 = icmp ult i64 %h3, %size
  %ok4 = icmp ult i64 %h4, %size
  %ok12 = and i1 %ok1, %ok2b
  %ok34 = and i1 %ok3, %ok4
  %okall = and i1 %ok12, %ok34
  br i1 %okall, label %hexbody, label %bad
hexbody:
  %hp1 = getelementptr i8, ptr %data, i64 %h1
  %hb1 = load i8, ptr %hp1
  %hp2 = getelementptr i8, ptr %data, i64 %h2
  %hb2 = load i8, ptr %hp2
  %hp3 = getelementptr i8, ptr %data, i64 %h3
  %hb3 = load i8, ptr %hp3
  %hp4 = getelementptr i8, ptr %data, i64 %h4
  %hb4 = load i8, ptr %hp4
  %v1 = call i32 @dp_hex(i8 %hb1)
  %v2 = call i32 @dp_hex(i8 %hb2)
  %v3 = call i32 @dp_hex(i8 %hb3)
  %v4 = call i32 @dp_hex(i8 %hb4)
  %g1 = icmp sge i32 %v1, 0
  %g2 = icmp sge i32 %v2, 0
  %g3 = icmp sge i32 %v3, 0
  %g4 = icmp sge i32 %v4, 0
  %g12 = and i1 %g1, %g2
  %g34 = and i1 %g3, %g4
  %gall = and i1 %g12, %g34
  br i1 %gall, label %surrcheck, label %bad
surrcheck:
  %sh1 = shl i32 %v1, 12
  %sh2 = shl i32 %v2, 8
  %sh3 = shl i32 %v3, 4
  %sp1 = or i32 %sh1, %sh2
  %sp2 = or i32 %sp1, %sh3
  %code = or i32 %sp2, %v4
  %hd = sub i32 %code, 55296
  %high = icmp ult i32 %hd, 1024
  br i1 %high, label %paircheck, label %lowcheck
ok6:
  %r6 = add i64 %at, 6
  ret i64 %r6
lowcheck:
  %ld = sub i32 %code, 56320
  %lone = icmp ult i32 %ld, 1024
  br i1 %lone, label %bad, label %ok6
paircheck:
  %pstop = add i64 %at, 12
  %pfits = icmp ule i64 %pstop, %size
  br i1 %pfits, label %pairbytes, label %bad
pairbytes:
  %p6p = getelementptr i8, ptr %data, i64 6
  %b6 = load i8, ptr %p6p
  %at7 = add i64 %at, 7
  %p7p = getelementptr i8, ptr %data, i64 %at7
  %b7 = load i8, ptr %p7p
  %b6ok = icmp eq i8 %b6, 92
  %b7ok = icmp eq i8 %b7, 117
  %pok = and i1 %b6ok, %b7ok
  br i1 %pok, label %pairhex, label %bad
pairhex:
  %q1p = getelementptr i8, ptr %data, i64 8
  %qb1 = load i8, ptr %q1p
  %at9 = add i64 %at, 9
  %q2p = getelementptr i8, ptr %data, i64 %at9
  %qb2 = load i8, ptr %q2p
  %at10 = add i64 %at, 10
  %q3p = getelementptr i8, ptr %data, i64 %at10
  %qb3 = load i8, ptr %q3p
  %at11 = add i64 %at, 11
  %q4p = getelementptr i8, ptr %data, i64 %at11
  %qb4 = load i8, ptr %q4p
  %w1 = call i32 @dp_hex(i8 %qb1)
  %w2 = call i32 @dp_hex(i8 %qb2)
  %w3 = call i32 @dp_hex(i8 %qb3)
  %w4 = call i32 @dp_hex(i8 %qb4)
  %wg1 = icmp sge i32 %w1, 0
  %wg2 = icmp sge i32 %w2, 0
  %wg3 = icmp sge i32 %w3, 0
  %wg4 = icmp sge i32 %w4, 0
  %wg12 = and i1 %wg1, %wg2
  %wg34 = and i1 %wg3, %wg4
  %wgall = and i1 %wg12, %wg34
  br i1 %wgall, label %paircode, label %bad
paircode:
  %tsh1 = shl i32 %w1, 12
  %tsh2 = shl i32 %w2, 8
  %tsh3 = shl i32 %w3, 4
  %tp1 = or i32 %tsh1, %tsh2
  %tp2 = or i32 %tp1, %tsh3
  %code2 = or i32 %tp2, %w4
  %ld2 = sub i32 %code2, 56320
  %lowok = icmp ult i32 %ld2, 1024
  br i1 %lowok, label %okpair, label %bad
okpair:
  ret i64 %pstop
bad:
  ret i64 -1
}

define internal i64 @dp_skip_string(ptr %data, i64 %size, i64 %pos) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %inext, %advance ], [ %resume, %escaped ]
  %rem = sub i64 %size, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %tail
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %eq34 = icmp eq <32 x i8> %v, <i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34>
  %eq92 = icmp eq <32 x i8> %v, <i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92, i8 92>
  %lt32 = icmp ult <32 x i8> %v, <i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32>
  %combv1 = or <32 x i1> %eq34, %eq92
  %combv = or <32 x i1> %combv1, %lt32
  %comb = bitcast <32 x i1> %combv to i32
  %none = icmp eq i32 %comb, 0
  br i1 %none, label %advance, label %hit
advance:
  %inext = add i64 %i, 32
  br label %loop
hit:
  %idx32 = call i32 @llvm.cttz.i32(i32 %comb, i1 true)
  %idx = zext i32 %idx32 to i64
  %at = add i64 %i, %idx
  %bp = getelementptr i8, ptr %data, i64 %at
  %b = load i8, ptr %bp
  %isq = icmp eq i8 %b, 34
  br i1 %isq, label %close, label %btest
close:
  %r = add i64 %at, 1
  ret i64 %r
btest:
  %isbs = icmp eq i8 %b, 92
  br i1 %isbs, label %escape, label %bad
escape:
  %resume = call i64 @dp_escape_at(ptr %data, i64 %size, i64 %at)
  %rbad = icmp slt i64 %resume, 0
  br i1 %rbad, label %bad, label %escaped
escaped:
  br label %loop
tail:
  %rt = call i64 @dp_skip_string_scalar(ptr %data, i64 %size, i64 %i)
  ret i64 %rt
bad:
  ret i64 -1
}

; Scalar container tail: %pos is just after an opener, %depth the nesting
; including it. Strings go through the vectorised skip above.
define internal i64 @dp_skip_container_scalar(ptr %data, i64 %size, i64 %pos, i64 %depth) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %se, %strdone ], [ %inexto, %openh ], [ %inextc, %closeh ], [ %inexta, %advplain ]
  %d = phi i64 [ %depth, %entry ], [ %d, %strdone ], [ %deptho, %openh ], [ %depthc, %closeh ], [ %d, %advplain ]
  %inside = icmp ult i64 %i, %size
  br i1 %inside, label %cbyte, label %bad
cbyte:
  %cp = getelementptr i8, ptr %data, i64 %i
  %b = load i8, ptr %cp
  %q2 = icmp eq i8 %b, 34
  br i1 %q2, label %strh, label %struct
strh:
  %a2 = add i64 %i, 1
  %se = call i64 @dp_skip_string(ptr %data, i64 %size, i64 %a2)
  %sbad = icmp slt i64 %se, 0
  br i1 %sbad, label %bad, label %strdone
strdone:
  br label %loop
struct:
  %o1 = icmp eq i8 %b, 91
  %o2 = icmp eq i8 %b, 123
  %isopen2 = or i1 %o1, %o2
  br i1 %isopen2, label %openh, label %closetest
openh:
  %deptho = add i64 %d, 1
  %curmax = load i64, ptr @dp_maxdepth
  %bigger = icmp ugt i64 %deptho, %curmax
  %maxnext = select i1 %bigger, i64 %deptho, i64 %curmax
  store i64 %maxnext, ptr @dp_maxdepth
  %inexto = add i64 %i, 1
  br label %loop
closetest:
  %c1 = icmp eq i8 %b, 93
  %c2 = icmp eq i8 %b, 125
  %isclose = or i1 %c1, %c2
  br i1 %isclose, label %closeh, label %advh
closeh:
  %depthc = sub i64 %d, 1
  %inextc = add i64 %i, 1
  %done0 = icmp eq i64 %depthc, 0
  br i1 %done0, label %finish, label %loop
finish:
  ret i64 %inextc
advh:
  %isnl = icmp eq i8 %b, 10
  br i1 %isnl, label %advcount, label %advplain
advcount:
  %lc = load i64, ptr @dp_lines
  %lc1 = add i64 %lc, 1
  store i64 %lc1, ptr @dp_lines
  br label %advplain
advplain:
  %inexta = add i64 %i, 1
  br label %loop
bad:
  ret i64 -1
}

; Vectorised container skip: %pos is just after an opener, %depth the
; nesting including it; @dp_maxdepth is maintained by the caller.
define internal i64 @dp_skip_container_vec(ptr %data, i64 %size, i64 %pos, i64 %depth) {
entry:
  %lines0 = load i64, ptr @dp_lines
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %inext, %advance ], [ %rstr, %strh ], [ %inexto, %openh ], [ %inextc, %closeh ]
  %d = phi i64 [ %depth, %entry ], [ %d, %advance ], [ %d, %strh ], [ %deptho, %openh ], [ %depthc, %closeh ]
  %lines = phi i64 [ %lines0, %entry ], [ %linesfull, %advance ], [ %lineshit, %strh ], [ %lineshit, %openh ], [ %lineshit, %closeh ]
  %rem = sub i64 %size, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %tail
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %eq34 = icmp eq <32 x i8> %v, <i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34, i8 34>
  %eq91 = icmp eq <32 x i8> %v, <i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91, i8 91>
  %eq123 = icmp eq <32 x i8> %v, <i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123, i8 123>
  %eq93 = icmp eq <32 x i8> %v, <i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93, i8 93>
  %eq125 = icmp eq <32 x i8> %v, <i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125>
  %eq10 = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %ov1 = or <32 x i1> %eq91, %eq123
  %cv1 = or <32 x i1> %eq93, %eq125
  %sv1 = or <32 x i1> %ov1, %cv1
  %combv = or <32 x i1> %eq34, %sv1
  %comb = bitcast <32 x i1> %combv to i32
  %lfb = bitcast <32 x i1> %eq10 to i32
  %none = icmp eq i32 %comb, 0
  br i1 %none, label %advance, label %hit
advance:
  %pc = call i32 @llvm.ctpop.i32(i32 %lfb)
  %pc64 = zext i32 %pc to i64
  %linesfull = add i64 %lines, %pc64
  %inext = add i64 %i, 32
  br label %loop
hit:
  %idx32 = call i32 @llvm.cttz.i32(i32 %comb, i1 true)
  %below = shl i32 1, %idx32
  %mask = sub i32 %below, 1
  %lfpart = and i32 %lfb, %mask
  %pc2 = call i32 @llvm.ctpop.i32(i32 %lfpart)
  %pc264 = zext i32 %pc2 to i64
  %lineshit = add i64 %lines, %pc264
  %idx = zext i32 %idx32 to i64
  %at = add i64 %i, %idx
  %bp = getelementptr i8, ptr %data, i64 %at
  %b = load i8, ptr %bp
  %isq = icmp eq i8 %b, 34
  br i1 %isq, label %strh, label %btest
strh:
  %a2 = add i64 %at, 1
  %rstr = call i64 @dp_skip_string(ptr %data, i64 %size, i64 %a2)
  %sbad = icmp slt i64 %rstr, 0
  br i1 %sbad, label %bad, label %loop
btest:
  %iso = icmp eq i8 %b, 91
  br i1 %iso, label %openh, label %btest2
btest2:
  %iso2 = icmp eq i8 %b, 123
  br i1 %iso2, label %openh, label %closeh
openh:
  %deptho = add i64 %d, 1
  %curmax = load i64, ptr @dp_maxdepth
  %bigger = icmp ugt i64 %deptho, %curmax
  %maxnext = select i1 %bigger, i64 %deptho, i64 %curmax
  store i64 %maxnext, ptr @dp_maxdepth
  %inexto = add i64 %at, 1
  br label %loop
closeh:
  %depthc = sub i64 %d, 1
  %inextc = add i64 %at, 1
  %done0 = icmp eq i64 %depthc, 0
  br i1 %done0, label %finish, label %loop
finish:
  store i64 %lineshit, ptr @dp_lines
  ret i64 %inextc
tail:
  store i64 %lines, ptr @dp_lines
  %rt = call i64 @dp_skip_container_scalar(ptr %data, i64 %size, i64 %i, i64 %d)
  ret i64 %rt
bad:
  store i64 %lineshit, ptr @dp_lines
  ret i64 -1
}

define internal i64 @dp_skip_value(ptr %data, i64 %size, i64 %pos) {
entry:
  store i64 0, ptr @dp_maxdepth
  %inside = icmp ult i64 %pos, %size
  br i1 %inside, label %first, label %bad
first:
  %p = getelementptr i8, ptr %data, i64 %pos
  %c = load i8, ptr %p
  %quote = icmp eq i8 %c, 34
  br i1 %quote, label %string, label %brace
string:
  %a1x = add i64 %pos, 1
  %e = call i64 @dp_skip_string(ptr %data, i64 %size, i64 %a1x)
  ret i64 %e
brace:
  %openb = icmp eq i8 %c, 91
  %objb = icmp eq i8 %c, 123
  %isopen = or i1 %openb, %objb
  br i1 %isopen, label %container, label %scalar
container:
  store i64 1, ptr @dp_maxdepth
  %a1 = add i64 %pos, 1
  %e2 = call i64 @dp_skip_container_vec(ptr %data, i64 %size, i64 %a1, i64 1)
  ret i64 %e2
scalar:
  %e3 = call i64 @dp_skip_value_scalar(ptr %data, i64 %size, i64 %pos)
  ret i64 %e3
bad:
  ret i64 -1
}

define internal void @dp_record(i64 %start, i64 %end) {
entry:
  %bn = load i64, ptr @dp_bn
  %cap = load i64, ptr @dp_bcap
  %isfull = icmp sge i64 %bn, %cap
  br i1 %isfull, label %grow, label %store
grow:
  %dbl = shl i64 %cap, 1
  %hascap = icmp sgt i64 %cap, 0
  %newcap = select i1 %hascap, i64 %dbl, i64 1024
  %bytes = shl i64 %newcap, 3
  %ns = call ptr @j_alloc_permanent(i64 %bytes)
  %ne = call ptr @j_alloc_permanent(i64 %bytes)
  %olds = load ptr, ptr @dp_starts
  %hasolds = icmp ne ptr %olds, null
  br i1 %hasolds, label %copys, label %install
copys:
  %nb = shl i64 %bn, 3
  call void @llvm.memcpy.p0.p0.i64(ptr %ns, ptr %olds, i64 %nb, i1 false)
  %olde = load ptr, ptr @dp_ends
  call void @llvm.memcpy.p0.p0.i64(ptr %ne, ptr %olde, i64 %nb, i1 false)
  br label %install
install:
  store ptr %ns, ptr @dp_starts
  store ptr %ne, ptr @dp_ends
  store i64 %newcap, ptr @dp_bcap
  br label %store
store:
  %starts = load ptr, ptr @dp_starts
  %si = getelementptr i64, ptr %starts, i64 %bn
  store i64 %start, ptr %si
  %ends = load ptr, ptr @dp_ends
  %ei = getelementptr i64, ptr %ends, i64 %bn
  store i64 %end, ptr %ei
  %bn1 = add i64 %bn, 1
  store i64 %bn1, ptr @dp_bn
  ret void
}

; Scans the array elements starting at element start %cur until at least
; %target bytes are covered or the array ends. On success *%endp is the
; next element start (or the ']' position) and *%arrp is that position
; when the array ended, -1 otherwise. The elements scanned are recorded
; in @dp_starts/@dp_ends for dp_process. False on any anomaly.

define internal i1 @dp_bytes_eq(ptr %a, i64 %an, ptr %b, i64 %bn) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %same ]
  %done = icmp eq i64 %i, %an
  br i1 %done, label %lengths, label %body
body:
  %more = icmp ult i64 %i, %bn
  br i1 %more, label %cmp, label %no
cmp:
  %ap = getelementptr i8, ptr %a, i64 %i
  %bp = getelementptr i8, ptr %b, i64 %i
  %av = load i8, ptr %ap
  %bv = load i8, ptr %bp
  %eq = icmp eq i8 %av, %bv
  br i1 %eq, label %same, label %no
same:
  %next = add i64 %i, 1
  br label %loop
lengths:
  %eq2 = icmp eq i64 %an, %bn
  ret i1 %eq2
no:
  ret i1 false
}

; Lexicographic unsigned byte order, then shorter first (the string order
; the runtime comparison uses).
define internal i32 @dp_bytes_cmp(ptr %a, i64 %an, ptr %b, i64 %bn) {
entry:
  %short = icmp ult i64 %an, %bn
  %n = select i1 %short, i64 %an, i64 %bn
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %same ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %lengths, label %body
body:
  %ap = getelementptr i8, ptr %a, i64 %i
  %bp = getelementptr i8, ptr %b, i64 %i
  %av = load i8, ptr %ap
  %bv = load i8, ptr %bp
  %eq = icmp eq i8 %av, %bv
  br i1 %eq, label %same, label %diff
same:
  %next = add i64 %i, 1
  br label %loop
diff:
  %less = icmp ult i8 %av, %bv
  %r = select i1 %less, i32 -1, i32 1
  ret i32 %r
lengths:
  %equal = icmp eq i64 %an, %bn
  %lr = select i1 %short, i32 -1, i32 1
  %result = select i1 %equal, i32 0, i32 %lr
  ret i32 %result
}

; ------------------------------------------------------------ shared bits

define internal ptr @dp_at(i64 %offset) alwaysinline {
  %c = load ptr, ptr @dp_control
  %p = getelementptr i8, ptr %c, i64 %offset
  ret ptr %p
}

define internal ptr @dp_hdr(i64 %seq) alwaysinline {
  %off = shl i64 %seq, 6
  %o = add i64 %off, 266240
  %p = call ptr @dp_at(i64 %o)
  ret ptr %p
}

define internal ptr @dp_slotbuf(i64 %seq) alwaysinline {
  %cap = load i64, ptr @dp_slotcap
  %off = mul i64 %seq, %cap
  %base = load ptr, ptr @dp_buffers
  %p = getelementptr i8, ptr %base, i64 %off
  ret ptr %p
}

define internal ptr @dp_map(i64 %bytes) {
  %a = call i64 @mmap(i64 0, i64 %bytes, i32 3, i32 33, i32 -1, i64 0)
  %bad = icmp slt i64 %a, 0
  %p = inttoptr i64 %a to ptr
  %r = select i1 %bad, ptr null, ptr %p
  ret ptr %r
}

define internal void @dp_cleanup() {
  %c = load ptr, ptr @dp_control
  %hasc = icmp ne ptr %c, null
  br i1 %hasc, label %unc, label %bufcheck
unc:
  %ca = ptrtoint ptr %c to i64
  %cs = load i64, ptr @dp_control_size
  %u1 = call i32 @munmap(i64 %ca, i64 %cs)
  store ptr null, ptr @dp_control
  br label %bufcheck
bufcheck:
  %b = load ptr, ptr @dp_buffers
  %hasb = icmp ne ptr %b, null
  br i1 %hasb, label %unb, label %done
unb:
  %ba = ptrtoint ptr %b to i64
  %bs = load i64, ptr @dp_buffers_size
  %u2 = call i32 @munmap(i64 %ba, i64 %bs)
  store ptr null, ptr @dp_buffers
  br label %done
done:
  ret void
}

; Grows a {ptr, i64, i64} format buffer so it holds at least %need bytes,
; mirroring the runtime formatter's growth contract (page-rounded mmap).
define internal i1 @dp_buf_ensure(ptr %buf, i64 %need) {
  %lp = getelementptr { ptr, i64, i64 }, ptr %buf, i32 0, i32 1
  %cp = getelementptr { ptr, i64, i64 }, ptr %buf, i32 0, i32 2
  %len = load i64, ptr %lp
  %cap = load i64, ptr %cp
  %fits = icmp uge i64 %cap, %need
  br i1 %fits, label %doneok, label %grow
grow:
  %dbl = shl i64 %cap, 1
  %hascap = icmp sgt i64 %cap, 0
  %base = select i1 %hascap, i64 %dbl, i64 1048576
  %bigger = icmp ugt i64 %need, %base
  %want = select i1 %bigger, i64 %need, i64 %base
  %pp = add i64 %want, 4095
  %newcap = and i64 %pp, -4096
  %addr = call i64 @mmap(i64 0, i64 %newcap, i32 3, i32 34, i32 -1, i64 0)
  %bad = icmp slt i64 %addr, 0
  br i1 %bad, label %fail, label %move
move:
  %ndata = inttoptr i64 %addr to ptr
  %old = load ptr, ptr %buf
  %hasold = icmp ne ptr %old, null
  br i1 %hasold, label %copyold, label %install
copyold:
  %haslen = icmp sgt i64 %len, 0
  br i1 %haslen, label %dcopy, label %install
dcopy:
  call void @llvm.memcpy.p0.p0.i64(ptr %ndata, ptr %old, i64 %len, i1 false)
  %oa = ptrtoint ptr %old to i64
  %u = call i32 @munmap(i64 %oa, i64 %cap)
  br label %install
install:
  store ptr %ndata, ptr %buf
  store i64 %newcap, ptr %cp
  ret i1 true
doneok:
  ret i1 true
fail:
  ret i1 false
}

define internal i1 @dp_buf_byte(ptr %buf, i8 %c) {
  %lp = getelementptr { ptr, i64, i64 }, ptr %buf, i32 0, i32 1
  %len = load i64, ptr %lp
  %need = add i64 %len, 1
  %ok = call i1 @dp_buf_ensure(ptr %buf, i64 %need)
  br i1 %ok, label %store, label %fail
store:
  %data = load ptr, ptr %buf
  %p = getelementptr i8, ptr %data, i64 %len
  store i8 %c, ptr %p
  %len1 = add i64 %len, 1
  store i64 %len1, ptr %lp
  ret i1 true
fail:
  ret i1 false
}

define internal i1 @dp_buf_append(ptr %buf, ptr %src, i64 %n) {
  %lp = getelementptr { ptr, i64, i64 }, ptr %buf, i32 0, i32 1
  %len = load i64, ptr %lp
  %need = add i64 %len, %n
  %ok = call i1 @dp_buf_ensure(ptr %buf, i64 %need)
  br i1 %ok, label %copy, label %fail
copy:
  %data = load ptr, ptr %buf
  %p = getelementptr i8, ptr %data, i64 %len
  call void @llvm.memcpy.p0.p0.i64(ptr %p, ptr %src, i64 %n, i1 false)
  store i64 %need, ptr %lp
  ret i1 true
fail:
  ret i1 false
}

; ------------------------------------------------------- worker kind bits

; Adds the key bytes %b[0,%n) to this worker's group counts.
define internal void @dp_blob_add(ptr %b, i64 %n) {
entry:
  %nd = load i64, ptr @dp_ndist
  br label %findloop
findloop:
  %i = phi i64 [ 0, %entry ], [ %inext, %findnext ]
  %done = icmp eq i64 %i, %nd
  br i1 %done, label %append, label %findbody
findbody:
  %elen = load ptr, ptr @dp_elen
  %elp = getelementptr i64, ptr %elen, i64 %i
  %l = load i64, ptr %elp
  %same = icmp eq i64 %l, %n
  br i1 %same, label %cmplen, label %findnext
cmplen:
  %eoff = load ptr, ptr @dp_eoff
  %eop = getelementptr i64, ptr %eoff, i64 %i
  %o = load i64, ptr %eop
  %blob = load ptr, ptr @dp_blob
  %bp = getelementptr i8, ptr %blob, i64 %o
  %eq = call i1 @dp_bytes_eq(ptr %bp, i64 %l, ptr %b, i64 %n)
  br i1 %eq, label %hit, label %findnext
hit:
  %ecnt = load ptr, ptr @dp_ecnt
  %ecp = getelementptr i64, ptr %ecnt, i64 %i
  %cnt = load i64, ptr %ecp
  %cnt1 = add i64 %cnt, 1
  store i64 %cnt1, ptr %ecp
  ret void
findnext:
  %inext = add i64 %i, 1
  br label %findloop
append:
  %cap = load i64, ptr @dp_ecap
  %isfull = icmp sge i64 %nd, %cap
  br i1 %isfull, label %growentries, label %blobspace
growentries:
  %dbl = shl i64 %cap, 1
  %hascap = icmp sgt i64 %cap, 0
  %newcap = select i1 %hascap, i64 %dbl, i64 16
  %bytes = shl i64 %newcap, 3
  %no = call ptr @j_alloc_permanent(i64 %bytes)
  %nl = call ptr @j_alloc_permanent(i64 %bytes)
  %nc = call ptr @j_alloc_permanent(i64 %bytes)
  %hasold = icmp sgt i64 %nd, 0
  br i1 %hasold, label %copyentries, label %installentries
copyentries:
  %nb = shl i64 %nd, 3
  %eo = load ptr, ptr @dp_eoff
  call void @llvm.memcpy.p0.p0.i64(ptr %no, ptr %eo, i64 %nb, i1 false)
  %el = load ptr, ptr @dp_elen
  call void @llvm.memcpy.p0.p0.i64(ptr %nl, ptr %el, i64 %nb, i1 false)
  %ec = load ptr, ptr @dp_ecnt
  call void @llvm.memcpy.p0.p0.i64(ptr %nc, ptr %ec, i64 %nb, i1 false)
  br label %installentries
installentries:
  store ptr %no, ptr @dp_eoff
  store ptr %nl, ptr @dp_elen
  store ptr %nc, ptr @dp_ecnt
  store i64 %newcap, ptr @dp_ecap
  br label %blobspace
blobspace:
  %blen = load i64, ptr @dp_bloblen
  %bcap = load i64, ptr @dp_blobcap
  %need = add i64 %blen, %n
  %fits = icmp ule i64 %need, %bcap
  br i1 %fits, label %place, label %growblob
growblob:
  %dbl2 = shl i64 %bcap, 1
  %hasb = icmp sgt i64 %bcap, 0
  %base0 = select i1 %hasb, i64 %dbl2, i64 65536
  br label %gloop
gloop:
  %ncap = phi i64 [ %base0, %growblob ], [ %ncapnext, %gstep ]
  %enough = icmp uge i64 %ncap, %need
  br i1 %enough, label %gdone, label %gstep
gstep:
  %ncapnext = shl i64 %ncap, 1
  br label %gloop
gdone:
  %nb2 = call ptr @j_alloc_permanent(i64 %ncap)
  %haslen = icmp sgt i64 %blen, 0
  br i1 %haslen, label %copyblob, label %installblob
copyblob:
  %ob = load ptr, ptr @dp_blob
  call void @llvm.memcpy.p0.p0.i64(ptr %nb2, ptr %ob, i64 %blen, i1 false)
  br label %installblob
installblob:
  store ptr %nb2, ptr @dp_blob
  store i64 %ncap, ptr @dp_blobcap
  br label %place
place:
  %nd2 = load i64, ptr @dp_ndist
  %blen2 = load i64, ptr @dp_bloblen
  %blob2 = load ptr, ptr @dp_blob
  %dst = getelementptr i8, ptr %blob2, i64 %blen2
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %b, i64 %n, i1 false)
  %eoff2 = load ptr, ptr @dp_eoff
  %op2 = getelementptr i64, ptr %eoff2, i64 %nd2
  store i64 %blen2, ptr %op2
  %elen2 = load ptr, ptr @dp_elen
  %lp3 = getelementptr i64, ptr %elen2, i64 %nd2
  store i64 %n, ptr %lp3
  %ecnt2 = load ptr, ptr @dp_ecnt
  %cp3 = getelementptr i64, ptr %ecnt2, i64 %nd2
  store i64 1, ptr %cp3
  %blen3 = add i64 %blen2, %n
  store i64 %blen3, ptr @dp_bloblen
  %nd3 = add i64 %nd2, 1
  store i64 %nd3, ptr @dp_ndist
  ret void
}

; Publishes this worker's range (the recorded elements) into slot %seq.
; True when the range checked out completely.

; Next slot sequence number from the shared counter.

; The worker loop: claim ranges until the array ends or the reader stops
; the attempt. Never returns.
; Atomically adds %n to the shared claimed-elements counter (+8) and
; returns the previous value.

; The consumer loop: claim chunks of 128 elements, copy their ring
; entries (waiting for the producer's per-slot sequence word), process,
; publish the chunk slot. Never returns.
; The worker loop: workers take turns as the scanner. The lock holder
; scans the next element range (recording its boundaries) and hands the
; cursor on; whoever holds it processes its range outside the lock while
; the next worker scans. Ranges are byte-target sized, so processing
; overlaps scanning instead of serialising behind it. Never returns.

; ------------------------------------------------------------- parent bits

; After %aend (the ']'), the rest must be '}', then whitespace to EOF.
define internal i1 @dp_suffix_ok(ptr %data, i64 %size, i64 %aend, ptr %consumedp) {
  %p1 = add i64 %aend, 1
  %p2 = call i64 @dp_ws(ptr %data, i64 %size, i64 %p1)
  %inside = icmp ult i64 %p2, %size
  br i1 %inside, label %brace, label %fail
brace:
  %bp = getelementptr i8, ptr %data, i64 %p2
  %b = load i8, ptr %bp
  %isbrace = icmp eq i8 %b, 125
  br i1 %isbrace, label %boundary, label %fail
boundary:
  %p3 = add i64 %p2, 1
  %ateof = icmp uge i64 %p3, %size
  br i1 %ateof, label %ok, label %nextbyte
nextbyte:
  %nbp = getelementptr i8, ptr %data, i64 %p3
  %nb = load i8, ptr %nbp
  %issp = icmp eq i8 %nb, 32
  %istab = icmp eq i8 %nb, 9
  %isnl = icmp eq i8 %nb, 10
  %iscr = icmp eq i8 %nb, 13
  %w1 = or i1 %issp, %istab
  %w2 = or i1 %isnl, %iscr
  %ws = or i1 %w1, %w2
  br i1 %ws, label %ok, label %fail
ok:
  store i64 %p3, ptr %consumedp
  ret i1 true
fail:
  ret i1 false
}

; Adds one entry to the parent merge tables. False past the working cap.
define internal i1 @dp_madd(ptr %b, i64 %n, i64 %cnt) {
entry:
  %mn = load i64, ptr @dp_mn
  br label %findloop
findloop:
  %i = phi i64 [ 0, %entry ], [ %inext, %findnext ]
  %done = icmp eq i64 %i, %mn
  br i1 %done, label %append, label %findbody
findbody:
  %mlens = load ptr, ptr @dp_mlens
  %elp = getelementptr i64, ptr %mlens, i64 %i
  %l = load i64, ptr %elp
  %same = icmp eq i64 %l, %n
  br i1 %same, label %cmplen, label %findnext
cmplen:
  %mkeys = load ptr, ptr @dp_mkeys
  %kp = getelementptr ptr, ptr %mkeys, i64 %i
  %kb = load ptr, ptr %kp
  %eq = call i1 @dp_bytes_eq(ptr %kb, i64 %l, ptr %b, i64 %n)
  br i1 %eq, label %hit, label %findnext
hit:
  %mcounts = load ptr, ptr @dp_mcounts
  %ecp = getelementptr i64, ptr %mcounts, i64 %i
  %old = load i64, ptr %ecp
  %new = add i64 %old, %cnt
  store i64 %new, ptr %ecp
  ret i1 true
findnext:
  %inext = add i64 %i, 1
  br label %findloop
append:
  %mn2 = load i64, ptr @dp_mn
  %toomany = icmp sge i64 %mn2, 2048
  br i1 %toomany, label %fail, label %space
space:
  %cap = load i64, ptr @dp_mcap
  %isfull = icmp sge i64 %mn2, %cap
  br i1 %isfull, label %grow, label %place
grow:
  %dbl = shl i64 %cap, 1
  %hascap = icmp sgt i64 %cap, 0
  %newcap = select i1 %hascap, i64 %dbl, i64 16
  %bytes = shl i64 %newcap, 3
  %nk = call ptr @j_alloc_permanent(i64 %bytes)
  %nl = call ptr @j_alloc_permanent(i64 %bytes)
  %nc = call ptr @j_alloc_permanent(i64 %bytes)
  %hasold = icmp sgt i64 %mn2, 0
  br i1 %hasold, label %copyold, label %install
copyold:
  %nb = shl i64 %mn2, 3
  %okp = load ptr, ptr @dp_mkeys
  call void @llvm.memcpy.p0.p0.i64(ptr %nk, ptr %okp, i64 %nb, i1 false)
  %olp = load ptr, ptr @dp_mlens
  call void @llvm.memcpy.p0.p0.i64(ptr %nl, ptr %olp, i64 %nb, i1 false)
  %ocp = load ptr, ptr @dp_mcounts
  call void @llvm.memcpy.p0.p0.i64(ptr %nc, ptr %ocp, i64 %nb, i1 false)
  br label %install
install:
  store ptr %nk, ptr @dp_mkeys
  store ptr %nl, ptr @dp_mlens
  store ptr %nc, ptr @dp_mcounts
  store i64 %newcap, ptr @dp_mcap
  br label %place
place:
  %chunk = call ptr @j_alloc_permanent(i64 %n)
  %skips = icmp eq i64 %n, 0
  br i1 %skips, label %storeentry, label %copybytes
copybytes:
  call void @llvm.memcpy.p0.p0.i64(ptr %chunk, ptr %b, i64 %n, i1 false)
  br label %storeentry
storeentry:
  %mkeys9 = load ptr, ptr @dp_mkeys
  %kp2 = getelementptr ptr, ptr %mkeys9, i64 %mn2
  store ptr %chunk, ptr %kp2
  %mlens2 = load ptr, ptr @dp_mlens
  %lp2 = getelementptr i64, ptr %mlens2, i64 %mn2
  store i64 %n, ptr %lp2
  %mcounts2 = load ptr, ptr @dp_mcounts
  %cp2 = getelementptr i64, ptr %mcounts2, i64 %mn2
  store i64 %cnt, ptr %cp2
  %mn3 = add i64 %mn2, 1
  store i64 %mn3, ptr @dp_mn
  ret i1 true
fail:
  ret i1 false
}

define internal ptr @dp_mkobj(ptr %langval, i64 %count) {
  %obj = call ptr @j_object()
  %lk = call ptr @j_str(ptr @dp_key_lang, i64 4)
  call void @j_put(ptr %obj, ptr %lk, ptr %langval)
  %nk = call ptr @j_str(ptr @dp_key_n, i64 1)
  %dn = sitofp i64 %count to double
  %numv = call ptr @j_num(double %dn)
  call void @j_put(ptr %obj, ptr %nk, ptr %numv)
  ret ptr %obj
}

; Parent kind-3 combine: merge the published slots, sort the distinct
; keys into the runtime's string order (null first), and build the result
; array. Null when the merge ran past its working cap.
define internal ptr @dp_build_group(i64 %lo, i64 %hi) {
entry:
  store i64 0, ptr @dp_mn
  store i64 0, ptr @dp_mcap
  store i1 false, ptr @dp_mhasnull
  store i64 0, ptr @dp_mnullcount
  br label %seqloop
seqloop:
  %seq = phi i64 [ %lo, %entry ], [ %seqnext, %seqstep ]
  %done = icmp eq i64 %seq, %hi
  br i1 %done, label %sortphase, label %slotbody
slotbody:
  %buf = call ptr @dp_slotbuf(i64 %seq)
  %hn = load i64, ptr %buf
  %hnb = icmp ne i64 %hn, 0
  br i1 %hnb, label %mergenull, label %slothead
mergenull:
  %np4 = getelementptr i8, ptr %buf, i64 8
  %nc = load i64, ptr %np4
  %mnc = load i64, ptr @dp_mnullcount
  %mnc1 = add i64 %mnc, %nc
  store i64 %mnc1, ptr @dp_mnullcount
  store i1 true, ptr @dp_mhasnull
  br label %slothead
slothead:
  %ndp = getelementptr i8, ptr %buf, i64 16
  %nd = load i64, ptr %ndp
  %toomany = icmp ugt i64 %nd, 1000000
  br i1 %toomany, label %giveup, label %entloop
entloop:
  %ei = phi i64 [ 0, %slothead ], [ %einext, %entnext ]
  %epos = phi i64 [ 24, %slothead ], [ %eposnext, %entnext ]
  %edone = icmp eq i64 %ei, %nd
  br i1 %edone, label %seqstep, label %entbody
entbody:
  %ep2 = getelementptr i8, ptr %buf, i64 %epos
  %elen2 = load i64, ptr %ep2
  %ecp2 = getelementptr i8, ptr %ep2, i64 8
  %ecnt2 = load i64, ptr %ecp2
  %ebp = getelementptr i8, ptr %ep2, i64 16
  %epossub = add i64 %epos, 16
  %eposnext = add i64 %epossub, %elen2
  %einext = add i64 %ei, 1
  %added = call i1 @dp_madd(ptr %ebp, i64 %elen2, i64 %ecnt2)
  br i1 %added, label %entnext, label %giveup
entnext:
  br label %entloop
seqstep:
  %seqnext = add i64 %seq, 1
  br label %seqloop
sortphase:
  %mn = load i64, ptr @dp_mn
  br label %sortouter
sortouter:
  %oi = phi i64 [ 1, %sortphase ], [ %oinext, %oswapdone ]
  %odone = icmp sge i64 %oi, %mn
  br i1 %odone, label %buildphase, label %sortinnerinit
sortinnerinit:
  %mlens0 = load ptr, ptr @dp_mlens
  %op0 = getelementptr i64, ptr %mlens0, i64 %oi
  %tmplen = load i64, ptr %op0
  %mkeys0 = load ptr, ptr @dp_mkeys
  %okp0 = getelementptr ptr, ptr %mkeys0, i64 %oi
  %tmpkey = load ptr, ptr %okp0
  %mcounts0 = load ptr, ptr @dp_mcounts
  %ocp0 = getelementptr i64, ptr %mcounts0, i64 %oi
  %tmpcnt = load i64, ptr %ocp0
  %j0 = sub i64 %oi, 1
  br label %sortinner
sortinner:
  %j = phi i64 [ %j0, %sortinnerinit ], [ %jnext, %shift ]
  %jneg = icmp slt i64 %j, 0
  br i1 %jneg, label %placeback, label %cmpentry
cmpentry:
  %mlens1 = load ptr, ptr @dp_mlens
  %jlp = getelementptr i64, ptr %mlens1, i64 %j
  %jl = load i64, ptr %jlp
  %mkeys1 = load ptr, ptr @dp_mkeys
  %jkp = getelementptr ptr, ptr %mkeys1, i64 %j
  %jk = load ptr, ptr %jkp
  %cmp = call i32 @dp_bytes_cmp(ptr %jk, i64 %jl, ptr %tmpkey, i64 %tmplen)
  %gt = icmp sgt i32 %cmp, 0
  br i1 %gt, label %shift, label %placeback
shift:
  %mlens2 = load ptr, ptr @dp_mlens
  %slp = getelementptr i64, ptr %mlens2, i64 %j
  %sl = load i64, ptr %slp
  %mkeys2 = load ptr, ptr @dp_mkeys
  %skp = getelementptr ptr, ptr %mkeys2, i64 %j
  %sk = load ptr, ptr %skp
  %mcounts2 = load ptr, ptr @dp_mcounts
  %scp = getelementptr i64, ptr %mcounts2, i64 %j
  %sc = load i64, ptr %scp
  %j1 = add i64 %j, 1
  %dlp = getelementptr i64, ptr %mlens2, i64 %j1
  store i64 %sl, ptr %dlp
  %mkeys3 = load ptr, ptr @dp_mkeys
  %dkp = getelementptr ptr, ptr %mkeys3, i64 %j1
  store ptr %sk, ptr %dkp
  %mcounts3 = load ptr, ptr @dp_mcounts
  %dcp = getelementptr i64, ptr %mcounts3, i64 %j1
  store i64 %sc, ptr %dcp
  %jnext = sub i64 %j, 1
  br label %sortinner
placeback:
  %jfin = phi i64 [ %j, %sortinner ], [ %j, %cmpentry ]
  %dest = add i64 %jfin, 1
  %mlens3 = load ptr, ptr @dp_mlens
  %dlp2 = getelementptr i64, ptr %mlens3, i64 %dest
  store i64 %tmplen, ptr %dlp2
  %mkeys4 = load ptr, ptr @dp_mkeys
  %dkp2 = getelementptr ptr, ptr %mkeys4, i64 %dest
  store ptr %tmpkey, ptr %dkp2
  %mcounts4 = load ptr, ptr @dp_mcounts
  %dcp2 = getelementptr i64, ptr %mcounts4, i64 %dest
  store i64 %tmpcnt, ptr %dcp2
  br label %oswapdone
oswapdone:
  %oinext = add i64 %oi, 1
  br label %sortouter
buildphase:
  %arr = call ptr @j_array()
  %hasnull = load i1, ptr @dp_mhasnull
  br i1 %hasnull, label %pushnull, label %entriesloop
pushnull:
  %nullv = call ptr @j_null()
  %nullc = load i64, ptr @dp_mnullcount
  %nobj = call ptr @dp_mkobj(ptr %nullv, i64 %nullc)
  call void @j_push(ptr %arr, ptr %nobj)
  br label %entriesloop
entriesloop:
  %bi = phi i64 [ 0, %buildphase ], [ 0, %pushnull ], [ %binext, %bnext ]
  %mn2 = load i64, ptr @dp_mn
  %bdone = icmp eq i64 %bi, %mn2
  br i1 %bdone, label %built, label %bbody
bbody:
  %mkeys5 = load ptr, ptr @dp_mkeys
  %bkp = getelementptr ptr, ptr %mkeys5, i64 %bi
  %bk = load ptr, ptr %bkp
  %mlens5 = load ptr, ptr @dp_mlens
  %blp = getelementptr i64, ptr %mlens5, i64 %bi
  %bl = load i64, ptr %blp
  %mcounts5 = load ptr, ptr @dp_mcounts
  %bcp = getelementptr i64, ptr %mcounts5, i64 %bi
  %bc = load i64, ptr %bcp
  %sv = call ptr @j_str(ptr %bk, i64 %bl)
  %bobj = call ptr @dp_mkobj(ptr %sv, i64 %bc)
  call void @j_push(ptr %arr, ptr %bobj)
  %binext = add i64 %bi, 1
  br label %bnext
bnext:
  br label %entriesloop
built:
  ret ptr %arr
giveup:
  ret ptr null
}

; Fills the reader's format buffer with the compact identity output:
; prefix, the slots' element ranges in claim order, suffix.

define internal i1 @dp_eq8(ptr %a, ptr %b) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %same ]
  %done = icmp eq i64 %i, 8
  br i1 %done, label %yes, label %body
body:
  %ap = getelementptr i8, ptr %a, i64 %i
  %bp = getelementptr i8, ptr %b, i64 %i
  %av = load i8, ptr %ap
  %bv = load i8, ptr %bp
  %eq = icmp eq i8 %av, %bv
  br i1 %eq, label %same, label %no
same:
  %next = add i64 %i, 1
  br label %loop
yes:
  ret i1 true
no:
  ret i1 false
}

; Attempts the parallel path for the value starting at %start in the
; mapped %data of %size bytes. Returns 0 when not handled (the serial
; reader proceeds untouched), 1 when %fmtbuf holds the compact identity
; output, 2 when @j_input_docpar_value holds the result value. On 1 and 2,
; *%consumedp is the position just after the document's closing brace.

; First line feed at or after %pos, or %size.
define internal i64 @dp_find_lf(ptr %data, i64 %size, i64 %pos) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %inext, %advance ]
  %rem = sub i64 %size, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %scalar
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %e10 = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %bits = bitcast <32 x i1> %e10 to i32
  %none = icmp eq i32 %bits, 0
  br i1 %none, label %advance, label %hit
advance:
  %inext = add i64 %i, 32
  br label %loop
hit:
  %idx32 = call i32 @llvm.cttz.i32(i32 %bits, i1 true)
  %idx = zext i32 %idx32 to i64
  %r = add i64 %i, %idx
  ret i64 %r
scalar:
  %j = phi i64 [ %i, %loop ], [ %jnext, %sstep ]
  %inside = icmp ult i64 %j, %size
  br i1 %inside, label %sbyte, label %none2
sbyte:
  %sp = getelementptr i8, ptr %data, i64 %j
  %sb = load i8, ptr %sp
  %islf = icmp eq i8 %sb, 10
  br i1 %islf, label %found, label %sstep
found:
  ret i64 %j
sstep:
  %jnext = add i64 %j, 1
  br label %scalar
none2:
  ret i64 %size
}

; Line feeds in %data[%a,%b).
define internal i64 @dp_count_lf(ptr %data, i64 %size, i64 %a, i64 %b) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %a, %entry ], [ %inext, %advance ]
  %tot = phi i64 [ 0, %entry ], [ %totnext, %advance ]
  %rem = sub i64 %b, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %scalar
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %e10 = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %bits = bitcast <32 x i1> %e10 to i32
  %pc = call i32 @llvm.ctpop.i32(i32 %bits)
  %pc64 = zext i32 %pc to i64
  %totnext = add i64 %tot, %pc64
  %inext = add i64 %i, 32
  br label %advance
advance:
  br label %loop
scalar:
  %j = phi i64 [ %i, %loop ], [ %jnext, %sstep ]
  %stot = phi i64 [ %tot, %loop ], [ %stotnext, %sstep ]
  %inside = icmp ult i64 %j, %b
  br i1 %inside, label %sbyte, label %done
sbyte:
  %sp = getelementptr i8, ptr %data, i64 %j
  %sb = load i8, ptr %sp
  %islf = icmp eq i8 %sb, 10
  br i1 %islf, label %shas, label %sstep0
shas:
  %stot1 = add i64 %stot, 1
  br label %sstep
sstep0:
  br label %sstep
sstep:
  %stotnext = phi i64 [ %stot1, %shas ], [ %stot, %sstep0 ]
  %jnext = add i64 %j, 1
  br label %scalar
done:
  %r = phi i64 [ %stot, %scalar ]
  ret i64 %r
}


; The end (just after '}') of the next document at or after %pos, when
; its closing brace starts a line (byte 10, then '}'), or -1. This is
; only a candidate finder: dp_try_inner validates every segment by
; parsing it, so a wrong candidate can only cost a fallback.
define internal i64 @dp_next_docend(ptr %data, i64 %size, i64 %pos) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %pos, %entry ], [ %inext, %advance ]
  %rem = sub i64 %size, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %scalar
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %e10 = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %e125 = icmp eq <32 x i8> %v, <i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125, i8 125>
  %lfb = bitcast <32 x i1> %e10 to i32
  %rbb = bitcast <32 x i1> %e125 to i32
  %rbsh = lshr i32 %rbb, 1
  %cand = and i32 %lfb, %rbsh
  br label %crosscheck
crosscheck:
  %lp31 = add i64 %i, 31
  %lpp = getelementptr i8, ptr %data, i64 %lp31
  %lb = load i8, ptr %lpp
  %is31 = icmp eq i8 %lb, 10
  br i1 %is31, label %crossnext, label %candcheck
crossnext:
  %np32 = add i64 %i, 32
  %npp = getelementptr i8, ptr %data, i64 %np32
  %nb = load i8, ptr %npp
  %isbrace = icmp eq i8 %nb, 125
  br i1 %isbrace, label %crossfound, label %candcheck
crossfound:
  %cr = add i64 %np32, 1
  ret i64 %cr
candcheck:
  %hascand = icmp ne i32 %cand, 0
  br i1 %hascand, label %foundcand, label %advance
foundcand:
  %idx32 = call i32 @llvm.cttz.i32(i32 %cand, i1 true)
  %idx = zext i32 %idx32 to i64
  %at = add i64 %i, %idx
  %r = add i64 %at, 2
  ret i64 %r
advance:
  %inext = add i64 %i, 32
  br label %loop
scalar:
  %j = phi i64 [ %i, %loop ], [ %jnext, %sstep ]
  %j1 = add i64 %j, 1
  %jin = icmp ult i64 %j1, %size
  br i1 %jin, label %sbyte, label %notfound
sbyte:
  %sp = getelementptr i8, ptr %data, i64 %j
  %sb = load i8, ptr %sp
  %islf = icmp eq i8 %sb, 10
  br i1 %islf, label %snext, label %sstep
snext:
  %sp1 = getelementptr i8, ptr %data, i64 %j1
  %sb1 = load i8, ptr %sp1
  %isb2 = icmp eq i8 %sb1, 125
  br i1 %isb2, label %sfound, label %sstep
sfound:
  %r2 = add i64 %j1, 1
  ret i64 %r2
sstep:
  %jnext = add i64 %j, 1
  br label %scalar
notfound:
  ret i64 -1
}

define internal i1 @dp_eqn(ptr %a, ptr %b, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %same ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %yes, label %body
body:
  %ap = getelementptr i8, ptr %a, i64 %i
  %bp = getelementptr i8, ptr %b, i64 %i
  %av = load i8, ptr %ap
  %bv = load i8, ptr %bp
  %eq = icmp eq i8 %av, %bv
  br i1 %eq, label %same, label %no
same:
  %next = add i64 %i, 1
  br label %loop
yes:
  ret i1 true
no:
  ret i1 false
}

; Runtime structural validation of one value: the placeholder-none
; projection plan skips it with the runtime's own skipper, which returns
; the value end only for a well-formed value.
define internal i1 @dp_skip_ok(ptr %data, i64 %size, i64 %start, i64 %end) {
entry:
  %offp = alloca i64, align 8
  store i64 %start, ptr %offp
  %v = call ptr @j_parse_project(ptr %data, i64 %size, ptr %offp, ptr @dp_plan_none)
  %vbad = icmp eq ptr %v, null
  br i1 %vbad, label %no, label %offcheck
offcheck:
  %used = load i64, ptr %offp
  %ok = icmp eq i64 %used, %end
  ret i1 %ok
no:
  ret i1 false
}



; End of the value at %start by the runtime skipper, or -1.
define internal i64 @dp_skip_end(ptr %data, i64 %size, i64 %start) {
entry:
  %offp = alloca i64, align 8
  store i64 %start, ptr %offp
  %v = call ptr @j_parse_project(ptr %data, i64 %size, ptr %offp, ptr @dp_plan_none)
  %vbad = icmp eq ptr %v, null
  br i1 %vbad, label %bad, label %offcheck
offcheck:
  %used = load i64, ptr %offp
  %same = icmp eq i64 %used, %start
  br i1 %same, label %bad, label %done
done:
  ret i64 %used
bad:
  ret i64 -1
}

; True when %data[%a,%b) holds no control byte other than tab, line feed
; or carriage return. Such a byte is invalid anywhere in a JSON text
; (inside strings it must be escaped; outside, it is not whitespace), so
; the runtime skipper's string laxity on this point is covered here.
define internal i1 @dp_ctl_ok(ptr %data, i64 %size, i64 %a, i64 %b) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %a, %entry ], [ %inext, %advance ]
  %rem = sub i64 %b, %i
  %enough = icmp uge i64 %rem, 32
  br i1 %enough, label %block, label %scalar
block:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <32 x i8>, ptr %p, align 1
  %lt32 = icmp ult <32 x i8> %v, <i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32, i8 32>
  %e9 = icmp eq <32 x i8> %v, <i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9, i8 9>
  %e10 = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %e13 = icmp eq <32 x i8> %v, <i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13, i8 13>
  %ok1 = or <32 x i1> %e9, %e10
  %ok2 = or <32 x i1> %ok1, %e13
  %notok = xor <32 x i1> %ok2, <i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true, i1 true>
  %badv = and <32 x i1> %lt32, %notok
  %bits = bitcast <32 x i1> %badv to i32
  %any = icmp ne i32 %bits, 0
  br i1 %any, label %no, label %advance
advance:
  %inext = add i64 %i, 32
  br label %loop
scalar:
  %j = phi i64 [ %i, %loop ], [ %jnext, %sstep ]
  %inside = icmp ult i64 %j, %b
  br i1 %inside, label %sbyte, label %yes
sbyte:
  %sp = getelementptr i8, ptr %data, i64 %j
  %sb = load i8, ptr %sp
  %lt = icmp ult i8 %sb, 32
  br i1 %lt, label %sctl, label %sstep
sctl:
  %e9b = icmp eq i8 %sb, 9
  br i1 %e9b, label %sstep, label %sctl2
sctl2:
  %e10b = icmp eq i8 %sb, 10
  br i1 %e10b, label %sstep, label %sctl3
sctl3:
  %e13b = icmp eq i8 %sb, 13
  br i1 %e13b, label %sstep, label %no
sstep:
  %jnext = add i64 %j, 1
  br label %scalar
yes:
  ret i1 true
no:
  ret i1 false
}

; Kind 3 extraction inside one statuses element [%start,%end), already
; validated by dp_skip_ok. Only the shapes the serial evaluator would
; read as a string-or-null .user.lang are accepted; everything else
; fails so the caller falls back to the serial path.


; Walks one document segment [%s,%e): finds the single "statuses"
; member array and, per kind, counts its elements (kind 1) or extracts
; each element's .user.lang (kind 3, via dpv_extract_elem). Every member
; value and element is also validated with the runtime skipper. True
; only for the supported shape.
define internal i1 @dpv_walk_doc(i64 %s, i64 %e) {
entry:
  %data = load ptr, ptr @dp_data
  %fsize = load i64, ptr @dp_size
  %mode = load i32, ptr @dp_mode
  store i64 0, ptr @dpv_walk_count
  %is3 = icmp eq i32 %mode, 3
  br i1 %is3, label %resetblob, label %startwalk
resetblob:
  store i64 0, ptr @dp_ndist
  store i64 0, ptr @dp_bloblen
  store i1 false, ptr @dp_hasnull
  store i64 0, ptr @dp_nullcount
  br label %startwalk
startwalk:
  %ctlok = call i1 @dp_ctl_ok(ptr %data, i64 %fsize, i64 %s, i64 %e)
  br i1 %ctlok, label %ctlpassed, label %fail
ctlpassed:
  %p0 = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %s)
  %p0in = icmp ult i64 %p0, %e
  br i1 %p0in, label %bracechk, label %fail
bracechk:
  %bp = getelementptr i8, ptr %data, i64 %p0
  %bb = load i8, ptr %bp
  %isbrace = icmp eq i8 %bb, 123
  br i1 %isbrace, label %firstmember, label %fail
firstmember:
  %p1 = add i64 %p0, 1
  %pos = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %p1)
  %pin = icmp ult i64 %pos, %e
  br i1 %pin, label %firstbyte, label %fail
firstbyte:
  %fbp = getelementptr i8, ptr %data, i64 %pos
  %fbb = load i8, ptr %fbp
  %isclose = icmp eq i8 %fbb, 125
  br i1 %isclose, label %topdoneempty, label %quotechk
topdoneempty:
  br label %fail
quotechk:
  %isq = icmp eq i8 %fbb, 34
  br i1 %isq, label %loop, label %fail
loop:
  %lpos = phi i64 [ %pos, %quotechk ], [ %nextpos, %nextbyte ]
  %seen = phi i1 [ false, %quotechk ], [ %seennext, %nextbyte ]
  %k1 = add i64 %lpos, 1
  %kend = call i64 @dp_skip_string(ptr %data, i64 %fsize, i64 %k1)
  %kbad = icmp slt i64 %kend, 0
  br i1 %kbad, label %fail, label %kendchk
kendchk:
  %kover = icmp ugt i64 %kend, %e
  br i1 %kover, label %fail, label %keyinfo
keyinfo:
  %klen0 = sub i64 %kend, 1
  %klen = sub i64 %klen0, %k1
  %len8 = icmp eq i64 %klen, 8
  br i1 %len8, label %cmpkey, label %notstatuses
cmpkey:
  %kp = getelementptr i8, ptr %data, i64 %k1
  %keq = call i1 @dp_eqn(ptr %kp, ptr @dp_key_statuses, i64 8)
  br i1 %keq, label %isstatuses, label %notstatuses
isstatuses:
  br i1 %seen, label %fail, label %colonchk
notstatuses:
  br label %colonchk
colonchk:
  %issv = phi i1 [ true, %isstatuses ], [ false, %notstatuses ]
  %p2 = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %kend)
  %p2in = icmp ult i64 %p2, %e
  br i1 %p2in, label %colonbyte, label %fail
colonbyte:
  %cp = getelementptr i8, ptr %data, i64 %p2
  %cb = load i8, ptr %cp
  %iscolon = icmp eq i8 %cb, 58
  br i1 %iscolon, label %valuepos, label %fail
valuepos:
  %p3 = add i64 %p2, 1
  %vpos = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %p3)
  %vin = icmp ult i64 %vpos, %e
  br i1 %vin, label %valuehandle, label %fail
valuehandle:
  br i1 %issv, label %statusesvalue, label %othervalue
othervalue:
  %vend = call i64 @dp_skip_value(ptr %data, i64 %fsize, i64 %vpos)
  %vbad = icmp slt i64 %vend, %vpos
  br i1 %vbad, label %fail, label %vendchk
vendchk:
  %vover = icmp ugt i64 %vend, %e
  br i1 %vover, label %fail, label %valdok
valdok:
  %okv = call i1 @dp_skip_ok(ptr %data, i64 %fsize, i64 %vpos, i64 %vend)
  br i1 %okv, label %afterval, label %fail
statusesvalue:
  %svp = getelementptr i8, ptr %data, i64 %vpos
  %svb = load i8, ptr %svp
  %isarr = icmp eq i8 %svb, 91
  br i1 %isarr, label %arrinit, label %fail
arrinit:
  %p4 = add i64 %vpos, 1
  %apos0 = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %p4)
  %apin = icmp ult i64 %apos0, %e
  br i1 %apin, label %arrfirstbyte, label %fail
arrfirstbyte:
  %abp = getelementptr i8, ptr %data, i64 %apos0
  %abb = load i8, ptr %abp
  %isclosea = icmp eq i8 %abb, 93
  br i1 %isclosea, label %arrempty, label %elemloop
arrempty:
  %aend = add i64 %apos0, 1
  br label %aftervalarr
elemloop:
  %epos = phi i64 [ %apos0, %arrfirstbyte ], [ %nextpos2, %arrnext ]
  %ecount = phi i64 [ 0, %arrfirstbyte ], [ %ecount1, %arrnext ]
  %eend = call i64 @dp_skip_end(ptr %data, i64 %fsize, i64 %epos)
  %ebad = icmp slt i64 %eend, %epos
  br i1 %ebad, label %fail, label %eendchk
eendchk:
  %eover = icmp ugt i64 %eend, %e
  br i1 %eover, label %fail, label %elemhandle
elemhandle:
  br label %elemcounted
elemcounted:
  %ecount1 = add i64 %ecount, 1
  store i64 %ecount1, ptr @dpv_walk_count
  %p5 = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %eend)
  %p5in = icmp ult i64 %p5, %e
  br i1 %p5in, label %sepbyte, label %fail
sepbyte:
  %sbp = getelementptr i8, ptr %data, i64 %p5
  %sbb = load i8, ptr %sbp
  %iscomma = icmp eq i8 %sbb, 44
  br i1 %iscomma, label %arrcomma, label %closechk
arrcomma:
  %p6 = add i64 %p5, 1
  %nextpos2 = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %p6)
  %n2in = icmp ult i64 %nextpos2, %e
  br i1 %n2in, label %nextbyte2, label %fail
nextbyte2:
  %nbp2 = getelementptr i8, ptr %data, i64 %nextpos2
  %nbb2 = load i8, ptr %nbp2
  %istrail = icmp eq i8 %nbb2, 93
  br i1 %istrail, label %fail, label %arrnext
arrnext:
  br label %elemloop
closechk:
  %isclosea2 = icmp eq i8 %sbb, 93
  br i1 %isclosea2, label %arrdone, label %fail
arrdone:
  %aend2 = add i64 %p5, 1
  br label %aftervalarr
aftervalarr:
  %apos = phi i64 [ %aend, %arrempty ], [ %aend2, %arrdone ]
  br label %afterval
afterval:
  %apos2 = phi i64 [ %vend, %valdok ], [ %apos, %aftervalarr ]
  %seennext = phi i1 [ %seen, %valdok ], [ true, %aftervalarr ]
  %p7 = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %apos2)
  %p7in = icmp ult i64 %p7, %e
  br i1 %p7in, label %sepbyte2, label %fail
sepbyte2:
  %sbp2 = getelementptr i8, ptr %data, i64 %p7
  %sbb2 = load i8, ptr %sbp2
  %iscomma2 = icmp eq i8 %sbb2, 44
  br i1 %iscomma2, label %aftercomma, label %closechk2
aftercomma:
  %p8 = add i64 %p7, 1
  %nextpos = call i64 @dp_ws(ptr %data, i64 %fsize, i64 %p8)
  %n8in = icmp ult i64 %nextpos, %e
  br i1 %n8in, label %nextbyte, label %fail
nextbyte:
  %nbp = getelementptr i8, ptr %data, i64 %nextpos
  %nbb = load i8, ptr %nbp
  %isq2 = icmp eq i8 %nbb, 34
  br i1 %isq2, label %loop, label %fail
closechk2:
  %isclose2 = icmp eq i8 %sbb2, 125
  br i1 %isclose2, label %topdone, label %fail
topdone:
  %tpos = add i64 %p7, 1
  br i1 %seennext, label %tailcheck, label %fail
tailcheck:
  %atend = icmp eq i64 %tpos, %e
  br i1 %atend, label %rettrue, label %fail
rettrue:
  ret i1 true
fail:
  ret i1 false
}

; One whole document segment for a worker (see dp_try_inner): kinds 1 and
; 3 parse it and read .statuses; kind 2 reformats it. True only when the
; segment is exactly one value and the shape is the supported one.
define internal i1 @dpv_doc(i64 %doc) {
entry:
  %offp = alloca i64, align 8
  %fmtbuf = alloca { ptr, i64, i64 }, align 8
  %starts = load ptr, ptr @dp_starts
  %sp = getelementptr i64, ptr %starts, i64 %doc
  %s = load i64, ptr %sp
  %ends = load ptr, ptr @dp_ends
  %ep = getelementptr i64, ptr %ends, i64 %doc
  %e = load i64, ptr %ep
  %data = load ptr, ptr @dp_data
  %size = load i64, ptr @dp_size
  %mode = load i32, ptr @dp_mode
  %is2 = icmp eq i32 %mode, 2
  br i1 %is2, label %kind2doc, label %parseshared
parseshared:
  %is3p = icmp eq i32 %mode, 3
  br i1 %is3p, label %kind3proj, label %walkgo
walkgo:
  %wok = call i1 @dpv_walk_doc(i64 %s, i64 %e)
  br i1 %wok, label %walkdone, label %fail
walkdone:
  %is1w = icmp eq i32 %mode, 1
  br i1 %is1w, label %kind1store, label %k3publish
kind1store:
  %cntw9 = load i64, ptr @dpv_walk_count
  %ctlw9 = load ptr, ptr @dp_control
  %coffw9 = shl i64 %doc, 3
  %cdstw909 = add i64 %coffw9, 4096
  %cdstw9 = getelementptr i8, ptr %ctlw9, i64 %cdstw909
  store i64 %cntw9, ptr %cdstw9
  br label %linesdoc
kind3proj:
  %docplan = load ptr, ptr @dp_docplan
  %plannull = icmp eq ptr %docplan, null
  br i1 %plannull, label %fail, label %projparse
projparse:
  store i64 %s, ptr %offp
  %pv = call ptr @j_parse_project(ptr %data, i64 %size, ptr %offp, ptr %docplan)
  %pvbad = icmp eq ptr %pv, null
  br i1 %pvbad, label %fail, label %projoff
projoff:
  %pused = load i64, ptr %offp
  %poffok = icmp eq i64 %pused, %e
  br i1 %poffok, label %projtag, label %fail
projtag:
  %pt = load i32, ptr %pv
  %pisobj = icmp eq i32 %pt, 6
  br i1 %pisobj, label %projstatuses, label %fail
projstatuses:
  %pskey = call ptr @j_str(ptr @dp_key_statuses, i64 8)
  %pst = call ptr @j_get(ptr %pv, ptr %pskey)
  %pstt = load i32, ptr %pst
  %pisarr = icmp eq i32 %pstt, 5
  br i1 %pisarr, label %projinit, label %fail
projinit:
  store i64 0, ptr @dp_ndist
  store i64 0, ptr @dp_bloblen
  store i1 false, ptr @dp_hasnull
  store i64 0, ptr @dp_nullcount
  %pnlp = getelementptr %V, ptr %pst, i32 0, i32 3
  %pnelems = load i64, ptr %pnlp
  br label %ploop
ploop:
  %pi = phi i64 [ 0, %projinit ], [ %pinext, %pnext ]
  %pdone9 = icmp eq i64 %pi, %pnelems
  br i1 %pdone9, label %k3publish, label %pbody
pbody:
  %pelem = call ptr @j_at(ptr %pst, i64 %pi)
  %pet = load i32, ptr %pelem
  %peisobj = icmp eq i32 %pet, 6
  br i1 %peisobj, label %puser, label %pnulltest
pnulltest:
  %peisnull = icmp eq i32 %pet, 0
  br i1 %peisnull, label %paddnull, label %fail
paddnull:
  store i1 true, ptr @dp_hasnull
  %pnc0 = load i64, ptr @dp_nullcount
  %pnc1 = add i64 %pnc0, 1
  store i64 %pnc1, ptr @dp_nullcount
  br label %pnext
puser:
  %pukey = call ptr @j_str(ptr @dp_key_user, i64 4)
  %puser2 = call ptr @j_get(ptr %pelem, ptr %pukey)
  %put = load i32, ptr %puser2
  %punull = icmp eq i32 %put, 0
  br i1 %punull, label %paddnull, label %pulangtest
pulangtest:
  %puobj = icmp eq i32 %put, 6
  br i1 %puobj, label %pulang, label %fail
pulang:
  %plkey = call ptr @j_str(ptr @dp_key_lang, i64 4)
  %plang = call ptr @j_get(ptr %puser2, ptr %plkey)
  %plt = load i32, ptr %plang
  %plnull = icmp eq i32 %plt, 0
  br i1 %plnull, label %paddnull, label %pstrtest
pstrtest:
  %plstr = icmp eq i32 %plt, 4
  br i1 %plstr, label %pstr, label %fail
pstr:
  %pllp = getelementptr %V, ptr %plang, i32 0, i32 3
  %pldp = getelementptr %V, ptr %plang, i32 0, i32 5
  %pllen = load i64, ptr %pllp
  %pldata = load ptr, ptr %pldp
  call void @dp_blob_add(ptr %pldata, i64 %pllen)
  br label %pnext
pnext:
  %pinext = add i64 %pi, 1
  br label %ploop

k3publish:
  %nd = load i64, ptr @dp_ndist
  br label %k3total
k3total:
  %ti = phi i64 [ 0, %k3publish ], [ %tinext, %ktentry ]
  %tot = phi i64 [ 24, %k3publish ], [ %totnext, %ktentry ]
  %tdone = icmp eq i64 %ti, %nd
  br i1 %tdone, label %k3write, label %ktbody
ktbody:
  %elen = load ptr, ptr @dp_elen
  %ep5 = getelementptr i64, ptr %elen, i64 %ti
  %el = load i64, ptr %ep5
  %tinext = add i64 %ti, 1
  %totsub = add i64 %tot, 16
  %totnext = add i64 %totsub, %el
  br label %ktentry
ktentry:
  br label %k3total
k3write:
  %tot2 = phi i64 [ %tot, %k3total ]
  %slotcap = load i64, ptr @dp_slotcap
  %fits = icmp ule i64 %tot2, %slotcap
  br i1 %fits, label %k3emit, label %fail
k3emit:
  %dst = call ptr @dp_slotbuf(i64 %doc)
  %hasnull = load i1, ptr @dp_hasnull
  %hn = zext i1 %hasnull to i64
  store i64 %hn, ptr %dst
  %nullc = load i64, ptr @dp_nullcount
  %d1 = getelementptr i8, ptr %dst, i64 8
  store i64 %nullc, ptr %d1
  %d2 = getelementptr i8, ptr %dst, i64 16
  store i64 %nd, ptr %d2
  br label %k3wloop
k3wloop:
  %wi = phi i64 [ 0, %k3emit ], [ %winext, %kww ]
  %wpos = phi i64 [ 24, %k3emit ], [ %wposnext, %kww ]
  %wdone = icmp eq i64 %wi, %nd
  br i1 %wdone, label %linesdoc, label %kwbody
kwbody:
  %elenw = load ptr, ptr @dp_elen
  %elp = getelementptr i64, ptr %elenw, i64 %wi
  %elw = load i64, ptr %elp
  %ecntw = load ptr, ptr @dp_ecnt
  %ecp = getelementptr i64, ptr %ecntw, i64 %wi
  %cntw = load i64, ptr %ecp
  %eoffw = load ptr, ptr @dp_eoff
  %eop = getelementptr i64, ptr %eoffw, i64 %wi
  %offw = load i64, ptr %eop
  %blobw = load ptr, ptr @dp_blob
  %srcb = getelementptr i8, ptr %blobw, i64 %offw
  %dstp = getelementptr i8, ptr %dst, i64 %wpos
  store i64 %elw, ptr %dstp
  %dstc = getelementptr i8, ptr %dstp, i64 8
  store i64 %cntw, ptr %dstc
  %dstb = getelementptr i8, ptr %dstp, i64 16
  call void @llvm.memcpy.p0.p0.i64(ptr %dstb, ptr %srcb, i64 %elw, i1 false)
  %wpsub = add i64 %wpos, 16
  %wposnext = add i64 %wpsub, %elw
  %winext = add i64 %wi, 1
  br label %kww
kww:
  br label %k3wloop
kind2doc:
  %fb0 = getelementptr { ptr, i64, i64 }, ptr %fmtbuf, i32 0, i32 0
  %fb1 = getelementptr { ptr, i64, i64 }, ptr %fmtbuf, i32 0, i32 1
  %fb2 = getelementptr { ptr, i64, i64 }, ptr %fmtbuf, i32 0, i32 2
  store ptr null, ptr %fb0
  store i64 0, ptr %fb1
  store i64 0, ptr %fb2
  %r2 = call i64 @j_reformat(ptr %data, i64 %size, i64 %s, ptr %fmtbuf, i32 0)
  %rok = icmp eq i64 %r2, %e
  br i1 %rok, label %k2len, label %fail
k2len:
  %flen = load i64, ptr %fb1
  %slotcap2 = load i64, ptr @dp_slotcap
  %fits2 = icmp ule i64 %flen, %slotcap2
  br i1 %fits2, label %k2store, label %fail
k2store:
  %fdata = load ptr, ptr %fb0
  %dst2 = call ptr @dp_slotbuf(i64 %doc)
  %haslen = icmp sgt i64 %flen, 0
  br i1 %haslen, label %docopy, label %k2count
docopy:
  call void @llvm.memcpy.p0.p0.i64(ptr %dst2, ptr %fdata, i64 %flen, i1 false)
  br label %k2count
k2count:
  %ctl2 = load ptr, ptr @dp_control
  %coff2 = shl i64 %doc, 3
  %cdst20 = add i64 %coff2, 4096
  %cdst2 = getelementptr i8, ptr %ctl2, i64 %cdst20
  store i64 %flen, ptr %cdst2
  br label %linesdoc
linesdoc:
  %nl = call i64 @dp_count_lf(ptr %data, i64 %size, i64 %s, i64 %e)
  %ctl3 = load ptr, ptr @dp_control
  %ndocs = load i64, ptr @dpv_ndocs
  %loff0 = shl i64 %ndocs, 3
  %loff1 = shl i64 %doc, 3
  %loff2 = add i64 %loff0, %loff1
  %loff = add i64 %loff2, 4096
  %ldst = getelementptr i8, ptr %ctl3, i64 %loff
  store i64 %nl, ptr %ldst
  ret i1 true
fail:
  ret i1 false
}

; The v4 worker loop: documents round-robin by worker index. Never
; returns; sets the shared fail flag instead of publishing on error.
define internal void @dpv_worker_run() {
entry:
  %c0c = call i32 @close(i32 0)
  %c1c = call i32 @close(i32 1)
  %c2c = call i32 @close(i32 2)
  %win = load i64, ptr @dp_windex
  br label %loop
loop:
  %doc = phi i64 [ %win, %entry ], [ %docnext, %step ]
  %ndocs = load i64, ptr @dpv_ndocs
  %done = icmp uge i64 %doc, %ndocs
  br i1 %done, label %exit0, label %failcheck
failcheck:
  %ctl = load ptr, ptr @dp_control
  %ff = load atomic i32, ptr %ctl acquire, align 4
  %failed = icmp ne i32 %ff, 0
  br i1 %failed, label %exit0, label %dowork
dowork:
  %ok = call i1 @dpv_doc(i64 %doc)
  br i1 %ok, label %step, label %markfail
markfail:
  %ctl2 = load ptr, ptr @dp_control
  store atomic i32 1, ptr %ctl2 seq_cst, align 4
  br label %exit0
step:
  %nw = load i64, ptr @dpv_nworkers
  %docnext = add i64 %doc, %nw
  br label %loop
exit0:
  call void @_exit(i32 0)
  unreachable
}

define internal i32 @dp_try_inner(ptr %data, i64 %size, i64 %start, ptr %fmtbuf, i32 %fmtflags, ptr %consumedp) {
entry:
  %statusp = alloca i32, align 4
  %mode = load i32, ptr @dp_mode
  %cnt0 = load i64, ptr @dpv_count
  %hascache = icmp sgt i64 %cnt0, 0
  br i1 %hascache, label %cachecheck, label %freshpath
cachecheck:
  %cb = load ptr, ptr @dpv_base
  %samebase = icmp eq ptr %cb, %data
  br i1 %samebase, label %cachesize, label %ret0
cachesize:
  %cs = load i64, ptr @dpv_size
  %samesize = icmp eq i64 %cs, %size
  br i1 %samesize, label %cachecur, label %ret0
cachecur:
  %cur0 = load i64, ptr @dpv_cur
  %curin = icmp ult i64 %cur0, %cnt0
  br i1 %curin, label %cachestart, label %ret0
cachestart:
  %cstarts = load ptr, ptr @dpv_starts
  %csp = getelementptr i64, ptr %cstarts, i64 %cur0
  %cstart = load i64, ptr %csp
  %startok = icmp eq i64 %cstart, %start
  br i1 %startok, label %serve, label %ret0
; Fresh attempts also require 64 MiB remaining, matching the
; whole-mapping size gate in j_docpar_try.
freshpath:
  %remain = sub i64 %size, %start
  %big = icmp uge i64 %remain, 67108864
  br i1 %big, label %fmtcheck, label %ret0
fmtcheck:
  %is2 = icmp eq i32 %mode, 2
  br i1 %is2, label %kind2check, label %workers
kind2check:
  %hasfmt = icmp ne ptr %fmtbuf, null
  br i1 %hasfmt, label %kind2flags, label %ret0
kind2flags:
  %compact = icmp eq i32 %fmtflags, 0
  br i1 %compact, label %workers, label %ret0
workers:
  %ov = call i32 @j_pipeline_override()
  %hasov = icmp sgt i32 %ov, 0
  br i1 %hasov, label %useov, label %countcpus
useov:
  br label %haveworkers
countcpus:
  %cpus = call i32 @j_pipeline_cpu_count()
  br label %haveworkers
haveworkers:
  %wreq = phi i32 [ %ov, %useov ], [ %cpus, %countcpus ]
  %cap31 = icmp sgt i32 %wreq, 31
  %wcap = select i1 %cap31, i32 31, i32 %wreq
  %enough2 = icmp sge i32 %wcap, 2
  br i1 %enough2, label %searchinit, label %ret0
searchinit:
  store i64 0, ptr @dp_bn
  %first = call i64 @dp_ws(ptr %data, i64 %size, i64 %start)
  %fin = icmp ult i64 %first, %size
  br i1 %fin, label %firstbyte, label %ret0
firstbyte:
  %fp = getelementptr i8, ptr %data, i64 %first
  %fb = load i8, ptr %fp
  %isbrace = icmp eq i8 %fb, 123
  br i1 %isbrace, label %densitychk, label %ret0
densitychk:
  %dend0 = add i64 %first, 65536
  %hasroom = icmp ult i64 %dend0, %size
  %dendx = select i1 %hasroom, i64 %dend0, i64 %size
  %nlf = call i64 @dp_count_lf(ptr %data, i64 %size, i64 %first, i64 %dendx)
  %dense = icmp uge i64 %nlf, 64
  br i1 %dense, label %searchloop, label %ret0
searchloop:
  %ss = phi i64 [ %first, %densitychk ], [ %nextstart, %foundnext ]
  %segend = call i64 @dp_next_docend(ptr %data, i64 %size, i64 %ss)
  %segok0 = icmp sgt i64 %segend, 0
  br i1 %segok0, label %candidate, label %ret0
candidate:
  %seglen = sub i64 %segend, %ss
  %segok = icmp uge i64 %seglen, 1048576
  br i1 %segok, label %recordseg, label %ret0
recordseg:
  call void @dp_record(i64 %ss, i64 %segend)
  %nextstart = call i64 @dp_ws(ptr %data, i64 %size, i64 %segend)
  %more = icmp ult i64 %nextstart, %size
  br i1 %more, label %nextbyte, label %segdone
nextbyte:
  %nbp = getelementptr i8, ptr %data, i64 %nextstart
  %nbb = load i8, ptr %nbp
  %isbrace3 = icmp eq i8 %nbb, 123
  br i1 %isbrace3, label %foundnext, label %ret0
foundnext:
  br label %searchloop
segdone:
  %nseg = load i64, ptr @dp_bn
  %enoughseg = icmp uge i64 %nseg, 2
  br i1 %enoughseg, label %maxinit, label %ret0
maxinit:
  br label %maxloop
maxloop:
  %mi = phi i64 [ 0, %maxinit ], [ %minext, %maxstep ]
  %maxseg = phi i64 [ 0, %maxinit ], [ %maxnext, %maxstep ]
  %mdone = icmp eq i64 %mi, %nseg
  br i1 %mdone, label %maxdone, label %maxbody
maxbody:
  %mstarts = load ptr, ptr @dp_starts
  %msp = getelementptr i64, ptr %mstarts, i64 %mi
  %ms = load i64, ptr %msp
  %mends = load ptr, ptr @dp_ends
  %mep = getelementptr i64, ptr %mends, i64 %mi
  %me = load i64, ptr %mep
  %mlen = sub i64 %me, %ms
  %mbigger = icmp ugt i64 %mlen, %maxseg
  %maxnext = select i1 %mbigger, i64 %mlen, i64 %maxseg
  %minext = add i64 %mi, 1
  br label %maxstep
maxstep:
  br label %maxloop
maxdone:
  %maxsegf = phi i64 [ %maxseg, %maxloop ]
  %toobig = icmp ugt i64 %maxsegf, 268435456
  br i1 %toobig, label %ret0, label %setup
setup:
  store i64 %nseg, ptr @dpv_ndocs
  %startsx = load ptr, ptr @dp_starts
  store ptr %startsx, ptr @dpv_starts
  %endsx = load ptr, ptr @dp_ends
  store ptr %endsx, ptr @dpv_ends
  store ptr %data, ptr @dp_data
  store i64 %size, ptr @dp_size
  %w64 = zext i32 %wcap to i64
  store i64 %w64, ptr @dpv_nworkers
  store i64 268435456, ptr @j_gc_threshold
  %ctln = shl i64 %nseg, 4
  %ctlsize0 = add i64 %ctln, 4096
  %ctlsize = add i64 %ctlsize0, 64
  %ctl = call ptr @dp_map(i64 %ctlsize)
  %ctlbad = icmp eq ptr %ctl, null
  br i1 %ctlbad, label %ret0, label %poolsetup
poolsetup:
  store ptr %ctl, ptr @dp_control
  store i64 %ctlsize, ptr @dp_control_size
  %is2b = icmp eq i32 %mode, 2
  br i1 %is2b, label %pool2, label %pool13check
pool2:
  %cap2a = shl i64 %maxsegf, 1
  %cap2 = add i64 %cap2a, 65536
  %poolbytes2 = mul i64 %cap2, %nseg
  %pool2m = call ptr @dp_map(i64 %poolbytes2)
  %pool2bad = icmp eq ptr %pool2m, null
  br i1 %pool2bad, label %cleanup0, label %pool2store
pool2store:
  store ptr %pool2m, ptr @dp_buffers
  store i64 %poolbytes2, ptr @dp_buffers_size
  store i64 %cap2, ptr @dp_slotcap
  br label %forkloop
pool13check:
  %is1b = icmp eq i32 %mode, 1
  br i1 %is1b, label %forkloop, label %pool3
pool3:
  %cap3 = add i64 %maxsegf, 1048576
  %poolbytes3 = mul i64 %cap3, %nseg
  %pool3m = call ptr @dp_map(i64 %poolbytes3)
  %pool3bad = icmp eq ptr %pool3m, null
  br i1 %pool3bad, label %cleanup0, label %pool3store
pool3store:
  store ptr %pool3m, ptr @dp_buffers
  store i64 %poolbytes3, ptr @dp_buffers_size
  store i64 %cap3, ptr @dp_slotcap
  br label %forkloop
forkloop:
  %fi = phi i32 [ 0, %pool2store ], [ 0, %pool13check ], [ 0, %pool3store ], [ %finext, %forked ]
  %spawned = phi i32 [ 0, %pool2store ], [ 0, %pool13check ], [ 0, %pool3store ], [ %spawnednext, %forked ]
  %ffail = phi i1 [ false, %pool2store ], [ false, %pool13check ], [ false, %pool3store ], [ %ffailnext, %forked ]
  %more2 = icmp slt i32 %fi, %wcap
  br i1 %more2, label %forkone, label %waitphase
forkone:
  %pid0 = call i32 @fork()
  %ischild0 = icmp eq i32 %pid0, 0
  br i1 %ischild0, label %child, label %parent
child:
  %iw = zext i32 %fi to i64
  store i64 %iw, ptr @dp_windex
  call void @dpv_worker_run()
  unreachable
parent:
  %okp = icmp sgt i32 %pid0, 0
  %slotp = getelementptr [32 x i32], ptr @dp_pids, i64 0, i32 %fi
  br i1 %okp, label %record, label %forked
record:
  store i32 %pid0, ptr %slotp
  br label %forked
forked:
  %inc = zext i1 %okp to i32
  %spawnednext = add i32 %spawned, %inc
  %badnow = xor i1 %okp, true
  %ffailnext = or i1 %ffail, %badnow
  %finext = add i32 %fi, 1
  br label %forkloop
waitphase:
  %spawnedf = phi i32 [ %spawned, %forkloop ]
  %ffailf = phi i1 [ %ffail, %forkloop ]
  br i1 %ffailf, label %setfail, label %waitloop
setfail:
  %ctl9 = load ptr, ptr @dp_control
  store atomic i32 1, ptr %ctl9 seq_cst, align 4
  br label %waitloop
waitloop:
  %wi = phi i32 [ 0, %waitphase ], [ 0, %setfail ], [ %winext, %waitstep ], [ %winextb, %waitstepbad ]
  %wallok = phi i1 [ true, %waitphase ], [ true, %setfail ], [ %wallok, %waitstep ], [ false, %waitstepbad ]
  %wdone2 = icmp sge i32 %wi, %spawnedf
  br i1 %wdone2, label %waitdone, label %waitone
waitone:
  %pp = getelementptr [32 x i32], ptr @dp_pids, i64 0, i32 %wi
  %wpid = load i32, ptr %pp
  %live = icmp sgt i32 %wpid, 0
  br i1 %live, label %dowait, label %waitstep
dowait:
  %r = call i32 @waitpid(i32 %wpid, ptr %statusp, i32 0)
  %reaped = icmp eq i32 %r, %wpid
  br i1 %reaped, label %checkstatus, label %waitstepbad
checkstatus:
  %st = load i32, ptr %statusp
  %sig = and i32 %st, 127
  %nosig = icmp eq i32 %sig, 0
  %shr = lshr i32 %st, 8
  %code8 = trunc i32 %shr to i8
  %code = zext i8 %code8 to i32
  %code0 = icmp eq i32 %code, 0
  %okst = and i1 %nosig, %code0
  br i1 %okst, label %waitstep, label %waitstepbad
waitstep:
  %winext = add i32 %wi, 1
  br label %waitloop
waitstepbad:
  %winextb = add i32 %wi, 1
  br label %waitloop
waitdone:
  br i1 %ffailf, label %cleanup0, label %waitscheck
waitscheck:
  br i1 %wallok, label %workerscheck, label %cleanup0
workerscheck:
  %ctl10 = load ptr, ptr @dp_control
  %ffv = load i32, ptr %ctl10
  %anyfail = icmp ne i32 %ffv, 0
  br i1 %anyfail, label %cleanup0, label %buildresults
buildresults:
  %is2c = icmp eq i32 %mode, 2
  br i1 %is2c, label %copycommon, label %build13check
build13check:
  %is1c = icmp eq i32 %mode, 1
  br i1 %is1c, label %copycommon1, label %copycounts
copycommon:
  br label %copycounts
copycommon1:
  br label %copycounts
copycounts:
  %nbytes = shl i64 %nseg, 3
  %counts = call ptr @j_alloc_permanent(i64 %nbytes)
  %ctl11 = load ptr, ptr @dp_control
  %csrc = getelementptr i8, ptr %ctl11, i64 4096
  call void @llvm.memcpy.p0.p0.i64(ptr %counts, ptr %csrc, i64 %nbytes, i1 false)
  store ptr %counts, ptr @dpv_counts
  %lines = call ptr @j_alloc_permanent(i64 %nbytes)
  %lsrc0 = shl i64 %nseg, 3
  %lsrc1 = add i64 %lsrc0, 4096
  %lsrc = getelementptr i8, ptr %ctl11, i64 %lsrc1
  call void @llvm.memcpy.p0.p0.i64(ptr %lines, ptr %lsrc, i64 %nbytes, i1 false)
  store ptr %lines, ptr @dpv_linesarr
  br label %aftercopy
aftercopy:
  %is1d = icmp eq i32 %mode, 1
  br i1 %is1d, label %cacheit, label %aftercopy2
aftercopy2:
  %is2d = icmp eq i32 %mode, 2
  br i1 %is2d, label %keeppool, label %buildvalues2
keeppool:
  br label %cacheit
build13check2:
  br label %buildvalues
buildvalues:
  br label %buildvalues2
buildvalues2:
  %nb2 = shl i64 %nseg, 3
  %values = call ptr @j_alloc_permanent(i64 %nb2)
  store ptr %values, ptr @dpv_values
  br label %vloop
vloop:
  %vi = phi i64 [ 0, %buildvalues2 ], [ %vinext, %vstep ]
  %vdone = icmp eq i64 %vi, %nseg
  br i1 %vdone, label %cacheit, label %vbody
vbody:
  %vnext = add i64 %vi, 1
  %gv = call ptr @dp_build_group(i64 %vi, i64 %vnext)
  %gvbad = icmp eq ptr %gv, null
  br i1 %gvbad, label %cleanup0, label %vstore
vstore:
  %vals = load ptr, ptr @dpv_values
  %vp = getelementptr ptr, ptr %vals, i64 %vi
  store ptr %gv, ptr %vp
  %vinext = add i64 %vi, 1
  br label %vstep
vstep:
  br label %vloop
cacheit:
  store i64 %nseg, ptr @dpv_count
  store ptr %data, ptr @dpv_base
  store i64 %size, ptr @dpv_size
  store i64 0, ptr @dpv_cur
  br label %cleanupctl
cleanupctl:
  %ctlc = load ptr, ptr @dp_control
  %ctlca = ptrtoint ptr %ctlc to i64
  %ctlcs = load i64, ptr @dp_control_size
  %uc = call i32 @munmap(i64 %ctlca, i64 %ctlcs)
  store ptr null, ptr @dp_control
  %mode9 = load i32, ptr @dp_mode
  %is2e = icmp eq i32 %mode9, 2
  br i1 %is2e, label %serve, label %dropPool
dropPool:
  %bufp9 = load ptr, ptr @dp_buffers
  %hasbuf9 = icmp ne ptr %bufp9, null
  br i1 %hasbuf9, label %unbuf, label %serve
unbuf:
  %bufa9 = ptrtoint ptr %bufp9 to i64
  %bufs9 = load i64, ptr @dp_buffers_size
  %ub = call i32 @munmap(i64 %bufa9, i64 %bufs9)
  store ptr null, ptr @dp_buffers
  br label %serve
serve:
  %cur1 = load i64, ptr @dpv_cur
  %cnt1 = load i64, ptr @dpv_count
  %curin1 = icmp ult i64 %cur1, %cnt1
  br i1 %curin1, label %servebody, label %ret0
servebody:
  %ends1 = load ptr, ptr @dpv_ends
  %ep1 = getelementptr i64, ptr %ends1, i64 %cur1
  %consumed = load i64, ptr %ep1
  store i64 %consumed, ptr %consumedp
  %larr = load ptr, ptr @dpv_linesarr
  %llp = getelementptr i64, ptr %larr, i64 %cur1
  %lc = load i64, ptr %llp
  store i64 %lc, ptr @j_input_docpar_lines
  store i1 true, ptr @j_parse_newline
  %cur2 = add i64 %cur1, 1
  store i64 %cur2, ptr @dpv_cur
  %mode1 = load i32, ptr @dp_mode
  %is2f = icmp eq i32 %mode1, 2
  br i1 %is2f, label %serve2, label %serve13check
serve13check:
  %is1f = icmp eq i32 %mode1, 1
  br i1 %is1f, label %serve1, label %serve3
serve1:
  %carr = load ptr, ptr @dpv_counts
  %cp1 = getelementptr i64, ptr %carr, i64 %cur1
  %cc = load i64, ptr %cp1
  %dn = sitofp i64 %cc to double
  %numv = call ptr @j_num(double %dn)
  store ptr %numv, ptr @j_input_docpar_value
  ret i32 2
serve3:
  %vvals = load ptr, ptr @dpv_values
  %vvp = getelementptr ptr, ptr %vvals, i64 %cur1
  %vv = load ptr, ptr %vvp
  store ptr %vv, ptr @j_input_docpar_value
  ret i32 2
serve2:
  %lp2 = getelementptr { ptr, i64, i64 }, ptr %fmtbuf, i32 0, i32 1
  %cp2 = getelementptr { ptr, i64, i64 }, ptr %fmtbuf, i32 0, i32 2
  store i64 0, ptr %lp2
  %data0 = load ptr, ptr %fmtbuf
  %hasdata = icmp ne ptr %data0, null
  br i1 %hasdata, label %append2, label %sanitize2
sanitize2:
  store i64 0, ptr %cp2
  br label %append2
append2:
  %lens = load ptr, ptr @dpv_counts
  %lnp = getelementptr i64, ptr %lens, i64 %cur1
  %ln = load i64, ptr %lnp
  %segp = call ptr @dp_slotbuf(i64 %cur1)
  %okf = call i1 @dp_buf_append(ptr %fmtbuf, ptr %segp, i64 %ln)
  br i1 %okf, label %serve2ok, label %ret0
serve2ok:
  ret i32 1
cleanup0:
  store i64 -1, ptr @j_input_docpar_lines
  call void @dp_cleanup()
  br label %ret0
ret0:
  ret i32 0
}

; Entry point for the mapped-file reader. The first attempt on a mapping
; that comes back unhandled blocks later attempts on the same mapping;
; handled documents keep the path open for the next document.
define i32 @j_docpar_try(ptr %data, i64 %size, i64 %start, ptr %fmtbuf, i32 %fmtflags, ptr %consumedp) {
entry:
  %mode = load i32, ptr @dp_mode
  %off = icmp eq i32 %mode, 0
  br i1 %off, label %ret0, label %sizegate
; Input-size eligibility gate: %size is the mapped file size (the
; reader maps regular files whole, see in_map in input.ll). Below
; 64 MiB, return unhandled before any boundary scan, worker fork, or
; tried/blocked bookkeeping, so the serial reader proceeds at once.
sizegate:
  %toosmall = icmp ult i64 %size, 67108864
  br i1 %toosmall, label %ret0, label %wcheck
wcheck:
  %w = call i1 @j_pipeline_is_worker()
  br i1 %w, label %ret0, label %blockedcheck
blockedcheck:
  %tb = load ptr, ptr @dp_tried_base
  %samebase = icmp eq ptr %tb, %data
  br i1 %samebase, label %bsize, label %mark
bsize:
  %ts = load i64, ptr @dp_tried_size
  %samesize = icmp eq i64 %ts, %size
  br i1 %samesize, label %isblocked, label %mark
isblocked:
  %bl = load i1, ptr @dp_blocked
  br i1 %bl, label %ret0, label %docall
mark:
  store ptr %data, ptr @dp_tried_base
  store i64 %size, ptr @dp_tried_size
  store i1 false, ptr @dp_blocked
  br label %docall
docall:
  %r = call i32 @dp_try_inner(ptr %data, i64 %size, i64 %start, ptr %fmtbuf, i32 %fmtflags, ptr %consumedp)
  %handled = icmp ne i32 %r, 0
  br i1 %handled, label %retv, label %nowblock
nowblock:
  store i1 true, ptr @dp_blocked
  br label %retv
retv:
  %rv = phi i32 [ %r, %docall ], [ %r, %nowblock ]
  ret i32 %rv
ret0:
  ret i32 0
}
