; Two-thread reading of mapped files of one JSON value per line under a
; projection plan. The file is cut into chunks of about 1 MiB that end at
; line ends. A helper thread takes chunks ahead of the reader and, for each
; line, validates the value and extracts the text the plan observes (see
; j_extract), so the reader parses a few bytes instead of the whole line.
; Chunks the helper has not claimed when the reader reaches them, or could
; not extract, are read as usual. The helper allocates nothing from the
; arena and writes no state the reader uses outside the chunk handshake.
;
; Chunk k covers [b(k), b(k+1)): b(0) = 0, and b(k) is the position after
; the first line feed at or after k MiB (or the file size). Each chunk has a
; state: 0 unclaimed, 1 helper working, 2 reader, 3 extracted, 4 failed.
; The helper only claims chunks in (m, m + 16), m being the chunk the reader
; is in, and uses slot k mod 16 for chunk k, so a slot is reused only after
; the reader has left the chunk that used it.

declare i64 @mmap(i64, i64, i32, i32, i32, i64)
declare i32 @munmap(i64, i64)
declare i64 @j_extract(ptr, i64, i64, ptr, ptr)

@pl_active = internal global i1 false
@pl_data = internal global ptr null
@pl_size = internal global i64 0
@pl_plan = internal global ptr null
@pl_chunks = internal global i64 0
@pl_state = internal global ptr null
@pl_main = internal global i64 0
@pl_stop = internal global i32 0
@pl_tid = internal global i32 0
@pl_stack = internal global ptr null
@pl_text = internal global ptr null
@pl_recs = internal global ptr null
@pl_counts = internal global [16 x i64] zeroinitializer
@pl_cur = internal global i64 -1
@pl_curend = internal global i64 0
@pl_curmode = internal global i1 false
@pl_cursor = internal global i64 0
@pl_sleep = internal constant [2 x i64] [i64 0, i64 20000]

; The extracted text of the value j_pipeline_record found.
@j_pipeline_text = global ptr null
@j_pipeline_length = global i64 0

; Chunk size, slot text capacity, records per slot (32 bytes each).
@pl_cs = internal constant i64 1048576
@pl_textcap = internal constant i64 4259840
@pl_reccap = internal constant i64 65536

; Ends the whole process; a thread's own exit would leave the helper running.
define void @j_exit(i32 %status) noreturn {
entry:
  %s = sext i32 %status to i64
  %r = call i64 asm sideeffect "syscall", "={rax},{rax},{rdi},~{rcx},~{r11},~{memory}"(i64 231, i64 %s)
  unreachable
}

define internal i64 @pl_sys4(i64 %n, i64 %a, i64 %b, i64 %c, i64 %d) {
entry:
  %r = call i64 asm sideeffect "syscall", "={rax},{rax},{rdi},{rsi},{rdx},{r10},~{rcx},~{r11},~{memory}"(i64 %n, i64 %a, i64 %b, i64 %c, i64 %d)
  ret i64 %r
}

; Index of the first line feed at or after %from, or %size. Mapped input is
; followed by at least a page of zero bytes, so whole blocks may be read.
define internal i64 @pl_newline(ptr %data, i64 %size, i64 %from) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %from, %entry ], [ %next, %more ]
  %inside = icmp ult i64 %i, %size
  br i1 %inside, label %body, label %none
body:
  %p = getelementptr i8, ptr %data, i64 %i
  %v = load <16 x i8>, ptr %p, align 1
  %eq = icmp eq <16 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %bits = bitcast <16 x i1> %eq to i16
  %zero = icmp eq i16 %bits, 0
  br i1 %zero, label %more, label %hit
more:
  %next = add i64 %i, 16
  br label %loop
hit:
  %idx16 = call i16 @llvm.cttz.i16(i16 %bits, i1 true)
  %idx = zext i16 %idx16 to i64
  %at = add i64 %i, %idx
  %over = icmp ugt i64 %at, %size
  %r = select i1 %over, i64 %size, i64 %at
  ret i64 %r
none:
  ret i64 %size
}

declare i16 @llvm.cttz.i16(i16, i1)

define internal i64 @pl_bound(i64 %k) {
entry:
  %size = load i64, ptr @pl_size
  %first = icmp eq i64 %k, 0
  br i1 %first, label %zero, label %check
zero:
  ret i64 0
check:
  %n = load i64, ptr @pl_chunks
  %past = icmp uge i64 %k, %n
  br i1 %past, label %all, label %find
all:
  ret i64 %size
find:
  %cs = load i64, ptr @pl_cs
  %from = mul i64 %k, %cs
  %data = load ptr, ptr @pl_data
  %nl = call i64 @pl_newline(ptr %data, i64 %size, i64 %from)
  %end = icmp uge i64 %nl, %size
  %after = add i64 %nl, 1
  %r = select i1 %end, i64 %size, i64 %after
  ret i64 %r
}

; Extracts chunk %k into its slot. False when any line is not a single value
; the extractor accepts.
define internal i1 @pl_fill(i64 %k) {
entry:
  %out = alloca { ptr, i64 }, align 8
  %data = load ptr, ptr @pl_data
  %size = load i64, ptr @pl_size
  %plan = load ptr, ptr @pl_plan
  %slot = and i64 %k, 15
  %textcap = load i64, ptr @pl_textcap
  %reccap = load i64, ptr @pl_reccap
  %texts = load ptr, ptr @pl_text
  %textoff = mul i64 %slot, %textcap
  %base = getelementptr i8, ptr %texts, i64 %textoff
  %allrecs = load ptr, ptr @pl_recs
  %recbytes = shl i64 %reccap, 5
  %recoff = mul i64 %slot, %recbytes
  %recs = getelementptr i8, ptr %allrecs, i64 %recoff
  store ptr %base, ptr %out
  %lenp = getelementptr { ptr, i64 }, ptr %out, i32 0, i32 1
  store i64 0, ptr %lenp
  %lo = call i64 @pl_bound(i64 %k)
  %k1 = add i64 %k, 1
  %hi = call i64 @pl_bound(i64 %k1)
  %limit = sub i64 %textcap, 64
  br label %ws
ws:
  %i = phi i64 [ %lo, %entry ], [ %inext, %wsstep ], [ %nl, %recorded ]
  %count = phi i64 [ 0, %entry ], [ %count, %wsstep ], [ %count1, %recorded ]
  %at = icmp ult i64 %i, %hi
  br i1 %at, label %wsbyte, label %done
wsbyte:
  %cp = getelementptr i8, ptr %data, i64 %i
  %c = load i8, ptr %cp
  %sp = icmp eq i8 %c, 32
  %tab = icmp eq i8 %c, 9
  %cr = icmp eq i8 %c, 13
  %lf = icmp eq i8 %c, 10
  %w1 = or i1 %sp, %tab
  %w2 = or i1 %cr, %lf
  %w = or i1 %w1, %w2
  br i1 %w, label %wsstep, label %record
wsstep:
  %inext = add i64 %i, 1
  br label %ws
record:
  %full = icmp uge i64 %count, %reccap
  br i1 %full, label %fail, label %line
line:
  %nl = call i64 @pl_newline(ptr %data, i64 %size, i64 %i)
  %linelen = sub i64 %nl, %i
  %len = load i64, ptr %lenp
  %worst = shl i64 %linelen, 2
  %need = add i64 %len, %worst
  %room = icmp ule i64 %need, %limit
  br i1 %room, label %extract, label %fail
extract:
  %e = call i64 @j_extract(ptr %data, i64 %size, i64 %i, ptr %plan, ptr %out)
  %ebad = icmp slt i64 %e, 0
  %eover = icmp ugt i64 %e, %nl
  %eno = or i1 %ebad, %eover
  br i1 %eno, label %fail, label %tail
tail:
  %j = phi i64 [ %e, %extract ], [ %jnext, %tailstep ]
  %more = icmp ult i64 %j, %nl
  br i1 %more, label %tailbyte, label %recorded
tailbyte:
  %tp = getelementptr i8, ptr %data, i64 %j
  %tc = load i8, ptr %tp
  %tsp = icmp eq i8 %tc, 32
  %ttab = icmp eq i8 %tc, 9
  %tcr = icmp eq i8 %tc, 13
  %t1 = or i1 %tsp, %ttab
  %t2 = or i1 %t1, %tcr
  %jnext = add i64 %j, 1
  br i1 %t2, label %tailstep, label %fail
tailstep:
  br label %tail
recorded:
  %newlen = load i64, ptr %lenp
  %textlen = sub i64 %newlen, %len
  %zp = getelementptr i8, ptr %base, i64 %newlen
  store i8 0, ptr %zp
  %padded = add i64 %newlen, 1
  store i64 %padded, ptr %lenp
  %roff = shl i64 %count, 5
  %rec = getelementptr i8, ptr %recs, i64 %roff
  store i64 %i, ptr %rec
  %r1 = getelementptr i8, ptr %rec, i64 8
  store i64 %e, ptr %r1
  %r2 = getelementptr i8, ptr %rec, i64 16
  store i64 %len, ptr %r2
  %r3 = getelementptr i8, ptr %rec, i64 24
  store i64 %textlen, ptr %r3
  %count1 = add i64 %count, 1
  br label %ws
done:
  %countp = getelementptr [16 x i64], ptr @pl_counts, i64 0, i64 %slot
  store i64 %count, ptr %countp
  ret i1 true
fail:
  ret i1 false
}

define internal void @pl_helper(ptr %context) {
entry:
  br label %pick
pick:
  %stop = load atomic i32, ptr @pl_stop acquire, align 4
  %stopping = icmp ne i32 %stop, 0
  br i1 %stopping, label %exit, label %window
window:
  %m = load atomic i64, ptr @pl_main acquire, align 8
  %n = load i64, ptr @pl_chunks
  %low = add i64 %m, 1
  %finished = icmp uge i64 %low, %n
  br i1 %finished, label %exit, label %range
range:
  %far0 = add i64 %m, 15
  %nm1 = sub i64 %n, 1
  %inside = icmp ult i64 %far0, %nm1
  %far = select i1 %inside, i64 %far0, i64 %nm1
  %states = load ptr, ptr @pl_state
  br label %scan
scan:
  %k = phi i64 [ %far, %range ], [ %km1, %next ]
  %below = icmp ult i64 %k, %low
  br i1 %below, label %idle, label %try
try:
  %sp = getelementptr i32, ptr %states, i64 %k
  %cx = cmpxchg ptr %sp, i32 0, i32 1 acq_rel acquire, align 4
  %won = extractvalue { i32, i1 } %cx, 1
  br i1 %won, label %work, label %next
next:
  %km1 = sub i64 %k, 1
  br label %scan
idle:
  %req = ptrtoint ptr @pl_sleep to i64
  %slept = call i64 @pl_sys4(i64 35, i64 %req, i64 0, i64 0, i64 0)
  br label %pick
work:
  %ok = call i1 @pl_fill(i64 %k)
  %st = select i1 %ok, i32 3, i32 4
  store atomic i32 %st, ptr %sp release, align 4
  br label %pick
exit:
  ret void
}

; Starts a helper thread on the stack ending at %top. The child calls
; @pl_helper and exits its thread; the kernel clears @pl_tid then.
define internal i64 @pl_clone(ptr %top) noinline {
entry:
  %r = call i64 asm sideeffect "syscall\0A\09testq %rax, %rax\0A\09jnz 1f\0A\09xorl %ebp, %ebp\0A\09andq $$-16, %rsp\0A\09xorl %edi, %edi\0A\09callq *%r12\0A\09movl $$60, %eax\0A\09xorl %edi, %edi\0A\09syscall\0A\09hlt\0A1:", "={rax},{rax},{rdi},{rsi},{rdx},{r10},{r8},{r12},~{rcx},~{r11},~{memory},~{dirflag},~{fpsr},~{flags}"(i64 56, i64 3477248, ptr %top, ptr @pl_tid, ptr @pl_tid, i64 0, ptr @pl_helper)
  ret i64 %r
}

define internal ptr @pl_map(i64 %bytes) {
entry:
  %a = call i64 @mmap(i64 0, i64 %bytes, i32 3, i32 34, i32 -1, i64 0)
  %bad = icmp slt i64 %a, 0
  %p = inttoptr i64 %a to ptr
  %r = select i1 %bad, ptr null, ptr %p
  ret ptr %r
}

; Starts reading the mapped %data of %size bytes, followed by zero bytes,
; with a helper thread when it is large enough to gain from one.
define void @j_pipeline_start(ptr %data, i64 %size, ptr %plan) {
entry:
  %cs = load i64, ptr @pl_cs
  %min = shl i64 %cs, 3
  %large = icmp uge i64 %size, %min
  br i1 %large, label %buffers, label %done
buffers:
  %have = load ptr, ptr @pl_stack
  %fresh = icmp eq ptr %have, null
  br i1 %fresh, label %allocate, label %setup
allocate:
  %stack = call ptr @pl_map(i64 1048576)
  %textcap = load i64, ptr @pl_textcap
  %textall = shl i64 %textcap, 4
  %text = call ptr @pl_map(i64 %textall)
  %reccap = load i64, ptr @pl_reccap
  %recall = shl i64 %reccap, 9
  %recs = call ptr @pl_map(i64 %recall)
  %s0 = icmp eq ptr %stack, null
  %t0 = icmp eq ptr %text, null
  %r0 = icmp eq ptr %recs, null
  %any1 = or i1 %s0, %t0
  %any = or i1 %any1, %r0
  br i1 %any, label %done, label %keep
keep:
  store ptr %text, ptr @pl_text
  store ptr %recs, ptr @pl_recs
  store ptr %stack, ptr @pl_stack
  br label %setup
setup:
  %csm1 = sub i64 %cs, 1
  %rounded = add i64 %size, %csm1
  %n = udiv i64 %rounded, %cs
  %statebytes = shl i64 %n, 2
  %states = call ptr @pl_map(i64 %statebytes)
  %nostates = icmp eq ptr %states, null
  br i1 %nostates, label %done, label %spawn
spawn:
  store ptr %data, ptr @pl_data
  store i64 %size, ptr @pl_size
  store ptr %plan, ptr @pl_plan
  store i64 %n, ptr @pl_chunks
  store ptr %states, ptr @pl_state
  store i64 0, ptr @pl_main
  store i32 0, ptr @pl_stop
  store i64 -1, ptr @pl_cur
  store i64 0, ptr @pl_curend
  store i1 false, ptr @pl_curmode
  store i64 0, ptr @pl_cursor
  %stackbase = load ptr, ptr @pl_stack
  %top = getelementptr i8, ptr %stackbase, i64 1048576
  %tid = call i64 @pl_clone(ptr %top)
  %failed = icmp slt i64 %tid, 0
  br i1 %failed, label %unspawned, label %running
unspawned:
  %sa = ptrtoint ptr %states to i64
  %u = call i32 @munmap(i64 %sa, i64 %statebytes)
  br label %done
running:
  store i1 true, ptr @pl_active
  br label %done
done:
  ret void
}

define void @j_pipeline_stop() {
entry:
  %active = load i1, ptr @pl_active
  br i1 %active, label %stop, label %done
stop:
  store atomic i32 1, ptr @pl_stop seq_cst, align 4
  br label %join
join:
  %t = load atomic i32, ptr @pl_tid acquire, align 4
  %gone = icmp eq i32 %t, 0
  br i1 %gone, label %release, label %wait
wait:
  %addr = ptrtoint ptr @pl_tid to i64
  %t64 = zext i32 %t to i64
  %w = call i64 @pl_sys4(i64 202, i64 %addr, i64 0, i64 %t64, i64 0)
  br label %join
release:
  %states = load ptr, ptr @pl_state
  %sa = ptrtoint ptr %states to i64
  %n = load i64, ptr @pl_chunks
  %statebytes = shl i64 %n, 2
  %u = call i32 @munmap(i64 %sa, i64 %statebytes)
  store i1 false, ptr @pl_active
  br label %done
done:
  ret void
}

; Position after the value that starts at %pos when the helper has extracted
; it, with its text in @j_pipeline_text and @j_pipeline_length; otherwise -1
; and the reader parses the value itself.
define i64 @j_pipeline_record(i64 %pos) {
entry:
  %active = load i1, ptr @pl_active
  br i1 %active, label %locate, label %none
locate:
  %curend = load i64, ptr @pl_curend
  %within = icmp ult i64 %pos, %curend
  br i1 %within, label %lookup, label %enter
enter:
  %cur0 = load i64, ptr @pl_cur
  %cur = add i64 %cur0, 1
  %n = load i64, ptr @pl_chunks
  %beyond = icmp uge i64 %cur, %n
  br i1 %beyond, label %none, label %claim
claim:
  store i64 %cur, ptr @pl_cur
  store atomic i64 %cur, ptr @pl_main release, align 8
  %cur1 = add i64 %cur, 1
  %end = call i64 @pl_bound(i64 %cur1)
  store i64 %end, ptr @pl_curend
  store i64 0, ptr @pl_cursor
  %states = load ptr, ptr @pl_state
  %sp = getelementptr i32, ptr %states, i64 %cur
  %cx = cmpxchg ptr %sp, i32 0, i32 2 acq_rel acquire, align 4
  %won = extractvalue { i32, i1 } %cx, 1
  br i1 %won, label %mine, label %wait
mine:
  store i1 false, ptr @pl_curmode
  br label %locate
wait:
  %st = load atomic i32, ptr %sp acquire, align 4
  %working = icmp eq i32 %st, 1
  br i1 %working, label %pause, label %settled
pause:
  call void asm sideeffect "pause", "~{memory}"()
  br label %wait
settled:
  %extracted = icmp eq i32 %st, 3
  store i1 %extracted, ptr @pl_curmode
  br label %locate
lookup:
  %mode = load i1, ptr @pl_curmode
  br i1 %mode, label %records, label %none
records:
  %c = load i64, ptr @pl_cur
  %slot = and i64 %c, 15
  %countp = getelementptr [16 x i64], ptr @pl_counts, i64 0, i64 %slot
  %count = load i64, ptr %countp
  %reccap = load i64, ptr @pl_reccap
  %recbytes = shl i64 %reccap, 5
  %recoff = mul i64 %slot, %recbytes
  %allrecs = load ptr, ptr @pl_recs
  %recs = getelementptr i8, ptr %allrecs, i64 %recoff
  %cursor0 = load i64, ptr @pl_cursor
  br label %seek
seek:
  %r = phi i64 [ %cursor0, %records ], [ %rnext, %behind ]
  %left = icmp ult i64 %r, %count
  br i1 %left, label %compare, label %missing
compare:
  %roff = shl i64 %r, 5
  %rec = getelementptr i8, ptr %recs, i64 %roff
  %start = load i64, ptr %rec
  %rnext = add i64 %r, 1
  %early = icmp ult i64 %start, %pos
  br i1 %early, label %behind, label %match
behind:
  br label %seek
match:
  store i64 %r, ptr @pl_cursor
  %same = icmp eq i64 %start, %pos
  br i1 %same, label %found, label %none
found:
  store i64 %rnext, ptr @pl_cursor
  %r1 = getelementptr i8, ptr %rec, i64 8
  %vend = load i64, ptr %r1
  %r2 = getelementptr i8, ptr %rec, i64 16
  %toff = load i64, ptr %r2
  %r3 = getelementptr i8, ptr %rec, i64 24
  %tlen = load i64, ptr %r3
  %texts = load ptr, ptr @pl_text
  %textcap = load i64, ptr @pl_textcap
  %slotoff = mul i64 %slot, %textcap
  %sbase = getelementptr i8, ptr %texts, i64 %slotoff
  %text = getelementptr i8, ptr %sbase, i64 %toff
  store ptr %text, ptr @j_pipeline_text
  store i64 %tlen, ptr @j_pipeline_length
  ret i64 %vend
missing:
  store i64 %count, ptr @pl_cursor
  br label %none
none:
  ret i64 -1
}
