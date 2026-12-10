; Parallel reading of mapped files of JSON values, one or more per line.
; The file is cut into chunks of about 1 MiB that end at line ends. Worker
; processes, forked through libmuffintop when the file is mapped, each run
; the whole program on the chunks they claim: their reader is confined to
; the chunk, and what the program writes to standard output goes to a
; shared buffer for the chunk. The reading process writes those buffers in
; order. A worker gives a chunk up (it is marked failed) as soon as anything
; there could differ from reading in order: a value its fast parser does not
; take, any write to standard error (errors, debug, stderr, halt_error), a
; halt, or output larger than its buffer. The reading process reads failed
; chunks, and chunks no worker has claimed when it gets there, itself, so
; messages, line numbers and halts come out as before.
;
; The processes share the input through its file mapping, and everything
; else through shared anonymous mappings made before the fork: a control
; block and the output buffers. Workers close the standard streams, and exit
; when no chunk is left, when told to stop, or when their parent has gone,
; so the reading process may exit by any path.
;
; Chunk k covers [b(k), b(k+1)): b(0) = 0, and b(k) is the position after
; the first line feed at or after k MiB (or the file size). A chunk state is
; one i32: its low byte is 0 unclaimed, 1 worker busy, 2 reader, 3 done,
; 4 failed, and the bits above it are the index of the worker that claimed
; the chunk. The claim sets both at once, so a busy chunk always names its
; owner: the reader never waits on a stale one. Workers only claim
; chunks in (m, m + 128), m being the chunk the reader is in, and chunk k
; uses slot k mod 128, so a slot is reused only after the reader has written
; out the chunk that used it.
;
; Control block: +0 reader's chunk (i64), +8 stop flag (i32), +64 slot
; records of 64 bytes (output length, first value start, line feeds from
; there to the chunk end, column at the end), +16384 chunk states (i32
; each).
;
; Diagnostics are off unless the command line turns them on from the
; environment (j_pipeline_configure): the reading process then reports to
; standard error the input's eligibility, the CPU count, the workers it asked
; for, the children it got, and what it took from them. The worker count may
; be overridden there for comparison; nothing else changes, and workers never
; report.

declare i64 @mmap(i64, i64, i32, i32, i32, i64)
declare i32 @munmap(i64, i64)
declare i32 @fork()
declare i32 @getpid()
declare i32 @getppid()
declare i32 @waitpid(i32, ptr, i32)
declare i64 @write(i32, ptr, i64)
declare i32 @close(i32)
declare i32 @mtrt_online_cpu_count()
declare i32 @nanosleep(ptr, ptr)
declare void @_exit(i32) noreturn
declare i32 @llvm.cttz.i32(i32, i1)
declare i16 @llvm.ctpop.i16(i16)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)

@pl_enabled = internal global i1 false
@pl_active = internal global i1 false
; 0 off, 1 armed (waiting for the first value), 2 armed (at the second).
@pl_armed = internal global i32 0
@pl_data = internal global ptr null
@pl_size = internal global i64 0
@pl_chunks = internal global i64 0
@pl_control = internal global ptr null
@pl_controlsize = internal global i64 0
@pl_out = internal global ptr null
@pl_parent = internal global i32 0
@pl_workers = internal global i32 0
@pl_pids = internal global [32 x i32] zeroinitializer
@pl_cpus = internal global i32 -1
@pl_sleep = internal constant [2 x i64] [i64 0, i64 20000]
; Reader side: the chunk it is in, where that chunk ends, and how it reads it.
@pl_cur = internal global i64 -1
@pl_curend = internal global i64 0
@pl_curdone = internal global i1 false
; Worker side.
@pl_worker = internal global i1 false
@pl_index = internal global i64 0
@pl_wchunk = internal global i64 0
@pl_wlen = internal global i64 0
@pl_wfailed = internal global i1 false
; Diagnostics (j_pipeline_configure): off unless the environment turns them
; on, and written by the reading process only.
@pl_profile = internal global i1 false
@pl_override = internal global i32 0
@pl_eligible = internal global i1 false
@pl_spawned = internal global i32 0
; 0 workers started, 1 no workers wanted, 2 no memory, 3 no child.
@pl_reason = internal global i32 0
@pl_usedchunks = internal global i64 0
@pl_usedbytes = internal global i64 0
@pl_parentclaims = internal global i64 0
@pl_diagbuf = internal global [256 x i8] zeroinitializer
@pl_diagprefix = private constant [16 x i8] c"jeqy: pipeline: "
@pl_sizefield = private constant [13 x i8] c"mapped size=\00"
@pl_eligiblefield = private constant [11 x i8] c" eligible=\00"
@pl_armedfield = private constant [8 x i8] c" armed=\00"
@pl_cpufield = private constant [5 x i8] c"cpu=\00"
@pl_workersfield = private constant [10 x i8] c" workers=\00"
@pl_spawnedfield = private constant [10 x i8] c" spawned=\00"
@pl_outcomefield = private constant [10 x i8] c" outcome=\00"
@pl_overridefield = private constant [11 x i8] c" override=\00"
@pl_usedfield = private constant [15 x i8] c"worker_chunks=\00"
@pl_bytesfield = private constant [19 x i8] c" worker_out_bytes=\00"
@pl_parentclaimsfield = private constant [16 x i8] c" parent_claims=\00"
@pl_chunksfield = private constant [9 x i8] c" chunks=\00"
@pl_yes = private constant [4 x i8] c"yes\00"
@pl_no = private constant [3 x i8] c"no\00"
@pl_ok = private constant [3 x i8] c"ok\00"
@pl_onecpu = private constant [7 x i8] c"serial\00"
@pl_nomem = private constant [10 x i8] c"no-memory\00"
@pl_nokids = private constant [12 x i8] c"no-children\00"

; The output of the chunk j_pipeline_chunk found, and how the reader's line
; and column move over it.
@j_pipeline_text = global ptr null
@j_pipeline_length = global i64 0
@j_pipeline_lines = global i64 0
@j_pipeline_column = global i64 0

; Chunk size, slots, output capacity per slot.
@pl_cs = internal constant i64 1048576
@pl_slots = internal constant i64 128
@pl_outcap = internal constant i64 4194304

define internal ptr @pl_at(i64 %offset) alwaysinline {
entry:
  %c = load ptr, ptr @pl_control
  %p = getelementptr i8, ptr %c, i64 %offset
  ret ptr %p
}

define internal ptr @pl_statep(i64 %k) alwaysinline {
entry:
  %off = shl i64 %k, 2
  %o = add i64 %off, 16384
  %p = call ptr @pl_at(i64 %o)
  ret ptr %p
}

; Field %field (0-3) of the record of the slot chunk %k uses.
define internal ptr @pl_slotp(i64 %k, i64 %field) alwaysinline {
entry:
  %slot = and i64 %k, 127
  %so = shl i64 %slot, 6
  %fo = shl i64 %field, 3
  %o1 = add i64 %so, %fo
  %o = add i64 %o1, 64
  %p = call ptr @pl_at(i64 %o)
  ret ptr %p
}

define internal ptr @pl_outp(i64 %k) alwaysinline {
entry:
  %slot = and i64 %k, 127
  %cap = load i64, ptr @pl_outcap
  %off = mul i64 %slot, %cap
  %out = load ptr, ptr @pl_out
  %p = getelementptr i8, ptr %out, i64 %off
  ret ptr %p
}

; ------------------------------------------------------------- diagnostics

; Turns the diagnostics on, and sets the worker count the reading process
; should start with: 0 keeps the host's CPU count. Nothing here changes what
; the pipeline does unless the diagnostics are on.
define void @j_pipeline_configure(i1 %profile, i32 %workers) {
entry:
  store i1 %profile, ptr @pl_profile
  store i32 %workers, ptr @pl_override
  ret void
}

; Whether the program is one the pipeline can read in parallel (see
; j_pipeline_enable's caller), for the diagnostics only.
define void @j_pipeline_set_eligible(i1 %eligible) {
entry:
  store i1 %eligible, ptr @pl_eligible
  ret void
}

; Appends %n bytes of %s to the diagnostic line at %pos.
define internal i64 @pl_lit(ptr %s, i64 %n, i64 %pos) {
entry:
  %dst = getelementptr i8, ptr @pl_diagbuf, i64 %pos
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %s, i64 %n, i1 false)
  %next = add i64 %pos, %n
  ret i64 %next
}

; The decimal digits of %v, at most 20.
define internal i64 @pl_digits(i64 %v) {
entry:
  br label %loop
loop:
  %n = phi i64 [ 1, %entry ], [ %nnext, %more ]
  %limit = phi i64 [ 10, %entry ], [ %limitnext, %more ]
  %full = icmp uge i64 %v, %limit
  %room = icmp ult i64 %n, 20
  %grow = and i1 %full, %room
  br i1 %grow, label %more, label %done
more:
  %nnext = add i64 %n, 1
  %limitnext = mul i64 %limit, 10
  br label %loop
done:
  ret i64 %n
}

; Appends the decimal digits of %v to the diagnostic line at %pos.
define internal i64 @pl_uint(i64 %pos, i64 %v) {
entry:
  %n = call i64 @pl_digits(i64 %v)
  %end = add i64 %pos, %n
  br label %loop
loop:
  %i = phi i64 [ %n, %entry ], [ %inext, %loop ]
  %value = phi i64 [ %v, %entry ], [ %shrink, %loop ]
  %at = add i64 %pos, %i
  %at1 = sub i64 %at, 1
  %digit = urem i64 %value, 10
  %code = add i64 %digit, 48
  %ch = trunc i64 %code to i8
  %p = getelementptr i8, ptr @pl_diagbuf, i64 %at1
  store i8 %ch, ptr %p
  %shrink = udiv i64 %value, 10
  %inext = sub i64 %i, 1
  %more = icmp ugt i64 %inext, 0
  br i1 %more, label %loop, label %done
done:
  ret i64 %end
}

; Writes the diagnostic line up to %pos, with its line feed, to standard
; error. A failed write only ends the diagnostics.
define internal void @pl_emit(i64 %pos) {
entry:
  %nl = getelementptr i8, ptr @pl_diagbuf, i64 %pos
  store i8 10, ptr %nl
  %len = add i64 %pos, 1
  br label %attempt
attempt:
  %done = phi i64 [ 0, %entry ], [ %next, %advance ], [ %done, %retry ]
  %tries = phi i32 [ 0, %entry ], [ %tries, %advance ], [ %triesnext, %retry ]
  %more = icmp ult i64 %done, %len
  br i1 %more, label %body, label %end
body:
  %at = getelementptr i8, ptr @pl_diagbuf, i64 %done
  %left = sub i64 %len, %done
  %w = call i64 @write(i32 2, ptr %at, i64 %left)
  %ok = icmp sgt i64 %w, 0
  br i1 %ok, label %advance, label %failed
advance:
  %next = add i64 %done, %w
  br label %attempt
failed:
  %many = icmp sgt i32 %tries, 3
  br i1 %many, label %end, label %retry
retry:
  %triesnext = add i32 %tries, 1
  br label %attempt
end:
  ret void
}

; The mapped input: whether a parallel reading could start, and whether this
; file is big enough for it.
define internal void @pl_report_start(i64 %size, i1 %armed) {
entry:
  %on = load i1, ptr @pl_profile
  br i1 %on, label %build, label %done
build:
  %p0 = call i64 @pl_lit(ptr @pl_diagprefix, i64 16, i64 0)
  %p1 = call i64 @pl_lit(ptr @pl_sizefield, i64 12, i64 %p0)
  %p2 = call i64 @pl_uint(i64 %p1, i64 %size)
  %p3 = call i64 @pl_lit(ptr @pl_eligiblefield, i64 10, i64 %p2)
  %eligible = load i1, ptr @pl_eligible
  %eword = select i1 %eligible, ptr @pl_yes, ptr @pl_no
  %elen = select i1 %eligible, i64 3, i64 2
  %p4 = call i64 @pl_lit(ptr %eword, i64 %elen, i64 %p3)
  %p5 = call i64 @pl_lit(ptr @pl_armedfield, i64 7, i64 %p4)
  %armed64 = zext i1 %armed to i64
  %p6 = call i64 @pl_uint(i64 %p5, i64 %armed64)
  call void @pl_emit(i64 %p6)
  br label %done
done:
  ret void
}

; The workers this file's reading process asked for, the children it got,
; and why it got none.
define internal void @pl_report_spawn() {
entry:
  %on = load i1, ptr @pl_profile
  br i1 %on, label %build, label %done
build:
  %p0 = call i64 @pl_lit(ptr @pl_diagprefix, i64 16, i64 0)
  %p1 = call i64 @pl_lit(ptr @pl_cpufield, i64 4, i64 %p0)
  %cpus = load i32, ptr @pl_cpus
  %cpus64 = sext i32 %cpus to i64
  %p2 = call i64 @pl_uint(i64 %p1, i64 %cpus64)
  %p3 = call i64 @pl_lit(ptr @pl_workersfield, i64 9, i64 %p2)
  %workers = load i32, ptr @pl_workers
  %workers64 = sext i32 %workers to i64
  %p4 = call i64 @pl_uint(i64 %p3, i64 %workers64)
  %p5 = call i64 @pl_lit(ptr @pl_spawnedfield, i64 9, i64 %p4)
  %spawned = load i32, ptr @pl_spawned
  %spawned64 = sext i32 %spawned to i64
  %p6 = call i64 @pl_uint(i64 %p5, i64 %spawned64)
  %p7 = call i64 @pl_lit(ptr @pl_outcomefield, i64 9, i64 %p6)
  %reason = load i32, ptr @pl_reason
  %one = icmp eq i32 %reason, 1
  %two = icmp eq i32 %reason, 2
  %three = icmp eq i32 %reason, 3
  %w0 = select i1 %one, ptr @pl_onecpu, ptr @pl_ok
  %l0 = select i1 %one, i64 6, i64 2
  %w1 = select i1 %two, ptr @pl_nomem, ptr %w0
  %l1 = select i1 %two, i64 9, i64 %l0
  %w2 = select i1 %three, ptr @pl_nokids, ptr %w1
  %l2 = select i1 %three, i64 11, i64 %l1
  %p8 = call i64 @pl_lit(ptr %w2, i64 %l2, i64 %p7)
  %override = load i32, ptr @pl_override
  %forced = icmp sgt i32 %override, 0
  br i1 %forced, label %overridden, label %emit
overridden:
  %p9 = call i64 @pl_lit(ptr @pl_overridefield, i64 10, i64 %p8)
  %override64 = sext i32 %override to i64
  %p10 = call i64 @pl_uint(i64 %p9, i64 %override64)
  br label %emit
emit:
  %end = phi i64 [ %p8, %build ], [ %p10, %overridden ]
  call void @pl_emit(i64 %end)
  br label %done
done:
  ret void
}

; What the reading process took from the workers, and what it read itself.
define internal void @pl_report_stop() {
entry:
  %on = load i1, ptr @pl_profile
  br i1 %on, label %build, label %done
build:
  %p0 = call i64 @pl_lit(ptr @pl_diagprefix, i64 16, i64 0)
  %p1 = call i64 @pl_lit(ptr @pl_usedfield, i64 14, i64 %p0)
  %used = load i64, ptr @pl_usedchunks
  %p2 = call i64 @pl_uint(i64 %p1, i64 %used)
  %p3 = call i64 @pl_lit(ptr @pl_bytesfield, i64 18, i64 %p2)
  %bytes = load i64, ptr @pl_usedbytes
  %p4 = call i64 @pl_uint(i64 %p3, i64 %bytes)
  %p5 = call i64 @pl_lit(ptr @pl_parentclaimsfield, i64 15, i64 %p4)
  %claimed = load i64, ptr @pl_parentclaims
  %p6 = call i64 @pl_uint(i64 %p5, i64 %claimed)
  %p7 = call i64 @pl_lit(ptr @pl_chunksfield, i64 8, i64 %p6)
  %chunks = load i64, ptr @pl_chunks
  %p8 = call i64 @pl_uint(i64 %p7, i64 %chunks)
  call void @pl_emit(i64 %p8)
  store i64 0, ptr @pl_usedchunks
  store i64 0, ptr @pl_usedbytes
  store i64 0, ptr @pl_parentclaims
  br label %done
done:
  ret void
}

; Turns parallel reading on for files mapped from now on. The caller has
; checked that the program reads each input on its own.
define void @j_pipeline_enable() {
entry:
  store i1 true, ptr @pl_enabled
  ret void
}

define i1 @j_pipeline_is_worker() {
entry:
  %w = load i1, ptr @pl_worker
  ret i1 %w
}

; Use one reader when the runtime cannot determine a usable count.
define internal i32 @pl_count_cpus() {
entry:
  %count = call i32 @mtrt_online_cpu_count()
  %valid = icmp sgt i32 %count, 0
  %result = select i1 %valid, i32 %count, i32 1
  ret i32 %result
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
  %v = load <32 x i8>, ptr %p, align 1
  %eq = icmp eq <32 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %bits = bitcast <32 x i1> %eq to i32
  %zero = icmp eq i32 %bits, 0
  br i1 %zero, label %more, label %hit
more:
  %next = add i64 %i, 32
  br label %loop
hit:
  %idx32 = call i32 @llvm.cttz.i32(i32 %bits, i1 true)
  %idx = zext i32 %idx32 to i64
  %at = add i64 %i, %idx
  %over = icmp ugt i64 %at, %size
  %r = select i1 %over, i64 %size, i64 %at
  ret i64 %r
none:
  ret i64 %size
}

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

define internal ptr @pl_map(i64 %bytes) {
entry:
  %a = call i64 @mmap(i64 0, i64 %bytes, i32 3, i32 33, i32 -1, i64 0)
  %bad = icmp slt i64 %a, 0
  %p = inttoptr i64 %a to ptr
  %r = select i1 %bad, ptr null, ptr %p
  ret ptr %r
}

; ---------------------------------------------------------------- workers

; Claims the next chunk for this worker and confines the reader (*%posp,
; *%endp) to it, or exits when there is none left or it should stop.
define internal void @pl_claim(ptr %posp, ptr %endp) {
entry:
  %parent = load i32, ptr @pl_parent
  %stopp = call ptr @pl_at(i64 8)
  %mainp = call ptr @pl_at(i64 0)
  %slots = load i64, ptr @pl_slots
  br label %pick
pick:
  %stop = load atomic i32, ptr %stopp acquire, align 4
  %stopping = icmp ne i32 %stop, 0
  br i1 %stopping, label %exit, label %alive
alive:
  %ppid = call i32 @getppid()
  %orphan = icmp ne i32 %ppid, %parent
  br i1 %orphan, label %exit, label %window
window:
  %m = load atomic i64, ptr %mainp acquire, align 8
  %n = load i64, ptr @pl_chunks
  %low = add i64 %m, 1
  %limit0 = add i64 %m, %slots
  %inside = icmp ult i64 %limit0, %n
  %limit = select i1 %inside, i64 %limit0, i64 %n
  br label %scan
; The nearest unclaimed chunk first, so the reader rarely reads one itself
; and every worker stays busy while it waits for the next.
scan:
  %k = phi i64 [ %low, %window ], [ %knext, %next ]
  %some = icmp ult i64 %k, %limit
  br i1 %some, label %try, label %none
; The claim carries this worker's index in the state word itself, so the
; chunk is never busy without an owner the reader could wait for.
try:
  %sp = call ptr @pl_statep(i64 %k)
  %me = load i64, ptr @pl_index
  %me32 = trunc i64 %me to i32
  %shifted = shl i32 %me32, 8
  %busy = or i32 %shifted, 1
  %cx = cmpxchg ptr %sp, i32 0, i32 %busy acq_rel acquire, align 4
  %won = extractvalue { i32, i1 } %cx, 1
  br i1 %won, label %claimed, label %next
next:
  %knext = add i64 %k, 1
  br label %scan
none:
    ; Every chunk up to the end is taken: nothing will be left for this worker.
  %toend = icmp eq i64 %limit, %n
  br i1 %toend, label %exit, label %idle
idle:
  %slept = call i32 @nanosleep(ptr @pl_sleep, ptr null)
  br label %pick
claimed:
  store i64 %k, ptr @pl_wchunk
  store i64 0, ptr @pl_wlen
  store i1 false, ptr @pl_wfailed
  %lo = call i64 @pl_bound(i64 %k)
  %k1 = add i64 %k, 1
  %hi = call i64 @pl_bound(i64 %k1)
  store i64 %lo, ptr %posp
  store i64 %hi, ptr %endp
  ret void
exit:
  call void @_exit(i32 0)
  unreachable
}

; Publishes the chunk this worker read, then claims the next one.
define void @j_pipeline_worker_next(ptr %posp, ptr %endp) {
entry:
  %k = load i64, ptr @pl_wchunk
  %failed = load i1, ptr @pl_wfailed
  br i1 %failed, label %publish, label %measure
; Where the chunk's first value starts, and the line feeds and the column
; from there to the chunk end, for the reader to account for.
measure:
  %data = load ptr, ptr @pl_data
  %size = load i64, ptr @pl_size
  %lo = call i64 @pl_bound(i64 %k)
  %k1 = add i64 %k, 1
  %hi = call i64 @pl_bound(i64 %k1)
  br label %ws
ws:
  %s = phi i64 [ %lo, %measure ], [ %snext, %wsstep ]
  %sin = icmp ult i64 %s, %hi
  br i1 %sin, label %wsbyte, label %counted0
wsbyte:
  %sp = getelementptr i8, ptr %data, i64 %s
  %sc = load i8, ptr %sp
  %isp = icmp eq i8 %sc, 32
  %itab = icmp eq i8 %sc, 9
  %icr = icmp eq i8 %sc, 13
  %ilf = icmp eq i8 %sc, 10
  %iw1 = or i1 %isp, %itab
  %iw2 = or i1 %icr, %ilf
  %iw = or i1 %iw1, %iw2
  %snext = add i64 %s, 1
  br i1 %iw, label %wsstep, label %countstart
wsstep:
  br label %ws
countstart:
  br label %count
count:
  %i = phi i64 [ %s, %countstart ], [ %inext, %countnext ]
  %lines = phi i64 [ 0, %countstart ], [ %linesnext, %countnext ]
  %last = phi i64 [ -1, %countstart ], [ %lastnext, %countnext ]
  %nl = call i64 @pl_newline(ptr %data, i64 %hi, i64 %i)
  %found = icmp ult i64 %nl, %hi
  %linesnext = add i64 %lines, 1
  %inext = add i64 %nl, 1
  %lastnext = select i1 %found, i64 %nl, i64 %last
  br i1 %found, label %countnext, label %counted
countnext:
  br label %count
counted0:
  br label %counted
counted:
  %first = phi i64 [ %hi, %counted0 ], [ %s, %count ]
  %flines = phi i64 [ 0, %counted0 ], [ %lines, %count ]
  %flast = phi i64 [ -1, %counted0 ], [ %last, %count ]
  %afterlast = add i64 %flast, 1
  %column = sub i64 %hi, %afterlast
  %firstp = call ptr @pl_slotp(i64 %k, i64 1)
  store i64 %first, ptr %firstp
  %linesp = call ptr @pl_slotp(i64 %k, i64 2)
  store i64 %flines, ptr %linesp
  %colp = call ptr @pl_slotp(i64 %k, i64 3)
  store i64 %column, ptr %colp
  %len = load i64, ptr @pl_wlen
  %lenp = call ptr @pl_slotp(i64 %k, i64 0)
  store i64 %len, ptr %lenp
  br label %publish
publish:
  %ok = phi i1 [ false, %entry ], [ true, %counted ]
  %state = select i1 %ok, i32 3, i32 4
  ; The state keeps naming this worker, as the claim left it.
  %me = load i64, ptr @pl_index
  %me32 = trunc i64 %me to i32
  %shifted = shl i32 %me32, 8
  %packed = or i32 %shifted, %state
  %statep = call ptr @pl_statep(i64 %k)
  store atomic i32 %packed, ptr %statep release, align 4
  call void @pl_claim(ptr %posp, ptr %endp)
  ret void
}

; Gives the worker's chunk up: the reader will read it itself.
define void @j_pipeline_worker_fail() {
entry:
  store i1 true, ptr @pl_wfailed
  ret void
}

define i1 @j_pipeline_worker_failed() {
entry:
  %f = load i1, ptr @pl_wfailed
  ret i1 %f
}

; Standard output of a worker: appended to its chunk's buffer.
define void @j_pipeline_worker_write(ptr %p, i64 %n) {
entry:
  %failed = load i1, ptr @pl_wfailed
  br i1 %failed, label %done, label %room
room:
  %len = load i64, ptr @pl_wlen
  %cap = load i64, ptr @pl_outcap
  %newlen = add i64 %len, %n
  %fits = icmp ule i64 %newlen, %cap
  br i1 %fits, label %copy, label %overflow
copy:
  %k = load i64, ptr @pl_wchunk
  %base = call ptr @pl_outp(i64 %k)
  %dst = getelementptr i8, ptr %base, i64 %len
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %p, i64 %n, i1 false)
  store i64 %newlen, ptr @pl_wlen
  br label %done
overflow:
  store i1 true, ptr @pl_wfailed
  br label %done
done:
  ret void
}

; -------------------------------------------------------- reading process

; Arms parallel reading of the mapped %data of %size bytes, followed by zero
; bytes, when it is enabled and the file large enough. Workers start at the
; file's second value if the first had line 1 to itself (pl_spawn).
define void @j_pipeline_start(ptr %data, i64 %size) {
entry:
  %enabled = load i1, ptr @pl_enabled
  %cs = load i64, ptr @pl_cs
  ; Four chunks' worth: parallel reading arms at 4 MiB of input.
  %min = shl i64 %cs, 2
  %large = icmp uge i64 %size, %min
  %go = and i1 %enabled, %large
  br i1 %go, label %arm, label %done
arm:
  store ptr %data, ptr @pl_data
  store i64 %size, ptr @pl_size
  store i32 1, ptr @pl_armed
  br label %done
done:
  call void @pl_report_start(i64 %size, i1 %go)
  ret void
}

; Forks the workers. True in a worker, which returns with the reader
; (*%posp, *%endp, *%bomp) confined to its first chunk.
define internal i1 @pl_spawn(ptr %posp, ptr %endp, ptr %bomp) {
entry:
  %data = load ptr, ptr @pl_data
  %size = load i64, ptr @pl_size
  %cs = load i64, ptr @pl_cs
  br label %cpus
cpus:
  %known = load i32, ptr @pl_cpus
  %unknown = icmp slt i32 %known, 0
  br i1 %unknown, label %countcpus, label %havecpus
countcpus:
  %counted = call i32 @pl_count_cpus()
  store i32 %counted, ptr @pl_cpus
  br label %havecpus
havecpus:
  %ncpu = phi i32 [ %known, %cpus ], [ %counted, %countcpus ]
  ; One worker per CPU: the reader mostly waits for them.
  %cbig = icmp sgt i32 %ncpu, 31
  %wcap = select i1 %cbig, i32 31, i32 %ncpu
  ; The diagnostics may ask for another number of workers, including none.
  %override = load i32, ptr @pl_override
  %forced = icmp sgt i32 %override, 0
  %profiled = load i1, ptr @pl_profile
  %useoverride = and i1 %forced, %profiled
  %workers = select i1 %useoverride, i32 %override, i32 %wcap
  store i32 %workers, ptr @pl_workers
  store i32 0, ptr @pl_spawned
  %some = icmp sgt i32 %workers, 1
  br i1 %some, label %buffers, label %serial
serial:
  store i32 1, ptr @pl_reason
  br label %parentdone
buffers:
  %have = load ptr, ptr @pl_out
  %fresh = icmp eq ptr %have, null
  br i1 %fresh, label %allocate, label %setup
allocate:
  %cap = load i64, ptr @pl_outcap
  %all = shl i64 %cap, 7
  %out = call ptr @pl_map(i64 %all)
  %nomem = icmp eq ptr %out, null
  br i1 %nomem, label %nomemory, label %keep
keep:
  store ptr %out, ptr @pl_out
  br label %setup
setup:
  %csm1 = sub i64 %cs, 1
  %rounded = add i64 %size, %csm1
  %n = udiv i64 %rounded, %cs
  %statebytes = shl i64 %n, 2
  %controlsize = add i64 %statebytes, 16384
  %control = call ptr @pl_map(i64 %controlsize)
  %nocontrol = icmp eq ptr %control, null
  br i1 %nocontrol, label %nomemory, label %spawn
nomemory:
  store i32 2, ptr @pl_reason
  br label %parentdone
spawn:
  store i64 %n, ptr @pl_chunks
  store ptr %control, ptr @pl_control
  store i64 %controlsize, ptr @pl_controlsize
  store i64 -1, ptr @pl_cur
  store i64 0, ptr @pl_curend
  store i1 false, ptr @pl_curdone
  store i32 0, ptr @pl_reason
  call void @pl_reap(i32 0)
  %self = call i32 @getpid()
  store i32 %self, ptr @pl_parent
  br label %forkloop
forkloop:
  %i = phi i32 [ 0, %spawn ], [ %inext, %forked ]
  %spawned = phi i32 [ 0, %spawn ], [ %spawnednext, %forked ]
  %more = icmp slt i32 %i, %workers
  br i1 %more, label %forkone, label %started
forkone:
  %pid = call i32 @fork()
  %ischild = icmp eq i32 %pid, 0
  br i1 %ischild, label %child, label %parent
child:
  store i1 true, ptr @pl_worker
  %i64 = zext i32 %i to i64
  store i64 %i64, ptr @pl_index
  %c0 = call i32 @close(i32 0)
  %c1 = call i32 @close(i32 1)
  %c2 = call i32 @close(i32 2)
  store i8 3, ptr %bomp
  call void @pl_claim(ptr %posp, ptr %endp)
  ret i1 true
parent:
  %ok = icmp sgt i32 %pid, 0
  ; A child's identity is the index of the fork that made it (pl_index), so
  ; its pid goes in the slot of that index. A failed fork leaves its slot
  ; empty instead of shifting every later worker to the slot before it.
  %slotp = getelementptr [32 x i32], ptr @pl_pids, i64 0, i32 %i
  br i1 %ok, label %record, label %forked
record:
  store i32 %pid, ptr %slotp
  br label %forked
forked:
  %inc = zext i1 %ok to i32
  %spawnednext = add i32 %spawned, %inc
  %inext = add i32 %i, 1
  br label %forkloop
started:
  store i32 %spawned, ptr @pl_spawned
  %any = icmp sgt i32 %spawned, 0
  br i1 %any, label %running, label %unspawned
unspawned:
  %ca = ptrtoint ptr %control to i64
  %u = call i32 @munmap(i64 %ca, i64 %controlsize)
  store i32 3, ptr @pl_reason
  br label %parentdone
running:
  store i1 true, ptr @pl_active
  br label %parentdone
parentdone:
  call void @pl_report_spawn()
  ret i1 false
}

; Ends parallel reading of the current file: tells the workers to stop and
; reaps those that have exited. The reader has every chunk by now, so the
; rest only exit; they are reaped before the next file's workers start (or
; by init). A worker that gets here has met something it cannot hand back,
; so it gives its chunk up and exits.
define void @j_pipeline_stop() {
entry:
  %worker = load i1, ptr @pl_worker
  br i1 %worker, label %workerexit, label %reader
workerexit:
  %k = load i64, ptr @pl_wchunk
  %me = load i64, ptr @pl_index
  %me32 = trunc i64 %me to i32
  %shifted = shl i32 %me32, 8
  %failed = or i32 %shifted, 4
  %wsp = call ptr @pl_statep(i64 %k)
  store atomic i32 %failed, ptr %wsp release, align 4
  call void @_exit(i32 0)
  unreachable
reader:
  store i32 0, ptr @pl_armed
  %active = load i1, ptr @pl_active
  br i1 %active, label %stop, label %done
stop:
  %stopp = call ptr @pl_at(i64 8)
  store atomic i32 1, ptr %stopp seq_cst, align 4
  call void @pl_reap(i32 1)
  br label %release
release:
  %control = load ptr, ptr @pl_control
  %ca = ptrtoint ptr %control to i64
  %size = load i64, ptr @pl_controlsize
  %u = call i32 @munmap(i64 %ca, i64 %size)
  store i1 false, ptr @pl_active
  call void @pl_report_stop()
  br label %done
done:
  ret void
}

; Reaps the workers of earlier files: those that have exited when %options
; is 1 (WNOHANG), all of them when it is 0.
define internal void @pl_reap(i32 %options) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %next ]
  %more = icmp ult i64 %i, 32
  br i1 %more, label %one, label %done
one:
  %pp = getelementptr [32 x i32], ptr @pl_pids, i64 0, i64 %i
  %pid = load i32, ptr %pp
  %live = icmp sgt i32 %pid, 0
  br i1 %live, label %wait, label %next
wait:
  %r = call i32 @waitpid(i32 %pid, ptr null, i32 %options)
  %reaped = icmp eq i32 %r, %pid
  %failed = icmp slt i32 %r, 0
  %gone = or i1 %reaped, %failed
  br i1 %gone, label %forget, label %next
forget:
  store i32 0, ptr %pp
  br label %next
next:
  %inext = add i64 %i, 1
  br label %loop
done:
  ret void
}

; True when worker %index has exited (it is reaped then).
define internal i1 @pl_worker_gone(i64 %index) {
entry:
  %pp = getelementptr [32 x i32], ptr @pl_pids, i64 0, i64 %index
  %pid = load i32, ptr %pp
  %reaped = icmp sle i32 %pid, 0
  br i1 %reaped, label %gone, label %check
check:
  %r = call i32 @waitpid(i32 %pid, ptr null, i32 1)
  %exited = icmp eq i32 %r, %pid
  br i1 %exited, label %forget, label %alive
forget:
  store i32 0, ptr %pp
  br label %gone
gone:
  ret i1 true
alive:
  ret i1 false
}

; For the reader at the value starting at %pos: when a worker has read the
; chunk from there to its end, the position after that chunk, with its
; output in @j_pipeline_text and @j_pipeline_length and the line feeds and
; final column in @j_pipeline_lines and @j_pipeline_column. Otherwise -1,
; and the reader reads the value itself.
; Before that, the reader's first values decide whether workers start: -2
; means this is a new worker, whose reader has been confined to its chunk.
define i64 @j_pipeline_chunk(i64 %pos, i64 %line, ptr %posp, ptr %endp, ptr %bomp) {
entry:
  %active = load i1, ptr @pl_active
  br i1 %active, label %locate, label %armcheck
armcheck:
  %armed = load i32, ptr @pl_armed
  switch i32 %armed, label %no [ i32 1, label %firstvalue i32 2, label %secondvalue ]
firstvalue:
  store i32 2, ptr @pl_armed
  ret i64 -1
secondvalue:
  store i32 0, ptr @pl_armed
  %online2 = icmp eq i64 %line, 2
  %cs = load i64, ptr @pl_cs
  %early = icmp ult i64 %pos, %cs
  %go = and i1 %online2, %early
  br i1 %go, label %spawn, label %no
spawn:
  %isworker = call i1 @pl_spawn(ptr %posp, ptr %endp, ptr %bomp)
  br i1 %isworker, label %worker, label %spawned
worker:
  ret i64 -2
spawned:
  %nowactive = load i1, ptr @pl_active
  br i1 %nowactive, label %locate, label %no
locate:
  %curend = load i64, ptr @pl_curend
  %within = icmp ult i64 %pos, %curend
  br i1 %within, label %none, label %enter
enter:
  %cur0 = load i64, ptr @pl_cur
  %cur = add i64 %cur0, 1
  %n = load i64, ptr @pl_chunks
  %beyond = icmp uge i64 %cur, %n
  br i1 %beyond, label %none, label %claim
claim:
  store i64 %cur, ptr @pl_cur
  %mainp = call ptr @pl_at(i64 0)
  store atomic i64 %cur, ptr %mainp release, align 8
  %cur1 = add i64 %cur, 1
  %end = call i64 @pl_bound(i64 %cur1)
  store i64 %end, ptr @pl_curend
  %sp = call ptr @pl_statep(i64 %cur)
  %cx = cmpxchg ptr %sp, i32 0, i32 2 acq_rel acquire, align 4
  %won = extractvalue { i32, i1 } %cx, 1
  br i1 %won, label %wonself, label %wait
wonself:
  ; Counted only for the diagnostics: the reader's own direct claims here,
  ; not the chunks it takes over from a failed or a missing worker.
  %profiling = load i1, ptr @pl_profile
  br i1 %profiling, label %claims, label %mine
claims:
  %claimed = load i64, ptr @pl_parentclaims
  %claimednext = add i64 %claimed, 1
  store i64 %claimednext, ptr @pl_parentclaims
  br label %mine
mine:
  store i1 false, ptr @pl_curdone
  br label %locate
wait:
  %spins = phi i64 [ 0, %claim ], [ %spinsnext, %spin ], [ 0, %sleep ]
  %st = load atomic i32, ptr %sp acquire, align 4
  %state = and i32 %st, 255
  %busy = icmp eq i32 %state, 1
  br i1 %busy, label %spin, label %settled
spin:
  %spinsnext = add i64 %spins, 1
  %long = icmp ugt i64 %spinsnext, 2000
  br i1 %long, label %nap, label %wait
nap:
  %owner32 = lshr i32 %st, 8
  %owner = zext i32 %owner32 to i64
  %gone = call i1 @pl_worker_gone(i64 %owner)
  br i1 %gone, label %abandoned, label %sleep
sleep:
  %slept = call i32 @nanosleep(ptr @pl_sleep, ptr null)
  br label %wait
abandoned:
  ; The worker died with the chunk (a fatal error); read it here.
  %again = load atomic i32, ptr %sp acquire, align 4
  %againstate = and i32 %again, 255
  %stillbusy = icmp eq i32 %againstate, 1
  br i1 %stillbusy, label %mine, label %settled
settled:
  %finalstate = phi i32 [ %state, %wait ], [ %againstate, %abandoned ]
  %done = icmp eq i32 %finalstate, 3
  store i1 %done, ptr @pl_curdone
  br label %locate
none:
  %curdone = load i1, ptr @pl_curdone
  %curend2 = load i64, ptr @pl_curend
  %within2 = icmp ult i64 %pos, %curend2
  %use = and i1 %curdone, %within2
  br i1 %use, label %first, label %no
first:
  ; Only a reader at the chunk's first value may take the worker's output.
  %c = load i64, ptr @pl_cur
  store i1 false, ptr @pl_curdone
  %firstp = call ptr @pl_slotp(i64 %c, i64 1)
  %fv = load i64, ptr %firstp
  %atfirst = icmp eq i64 %fv, %pos
  br i1 %atfirst, label %found, label %no
found:
  %lenp = call ptr @pl_slotp(i64 %c, i64 0)
  %len = load i64, ptr %lenp
  %linesp = call ptr @pl_slotp(i64 %c, i64 2)
  %lines = load i64, ptr %linesp
  %colp = call ptr @pl_slotp(i64 %c, i64 3)
  %col = load i64, ptr %colp
  %text = call ptr @pl_outp(i64 %c)
  store ptr %text, ptr @j_pipeline_text
  store i64 %len, ptr @j_pipeline_length
  store i64 %lines, ptr @j_pipeline_lines
  store i64 %col, ptr @j_pipeline_column
  %counted = load i1, ptr @pl_profile
  br i1 %counted, label %taken, label %kept
taken:
  %used = load i64, ptr @pl_usedchunks
  %usednext = add i64 %used, 1
  store i64 %usednext, ptr @pl_usedchunks
  %bytes = load i64, ptr @pl_usedbytes
  %bytesnext = add i64 %bytes, %len
  store i64 %bytesnext, ptr @pl_usedbytes
  br label %kept
kept:
  ret i64 %curend2
no:
  ret i64 -1
}

; The online CPU count, for docpar.ll's worker arithmetic.
define i32 @j_pipeline_cpu_count() {
  %n = call i32 @pl_count_cpus()
  ret i32 %n
}

; The diagnostics worker override (0 unless profiling asked for one), for
; docpar.ll: the same override the pipeline honours in pl_spawn.
define i32 @j_pipeline_override() {
entry:
  %profiled = load i1, ptr @pl_profile
  br i1 %profiled, label %read, label %none
read:
  %o = load i32, ptr @pl_override
  ret i32 %o
none:
  ret i32 0
}
