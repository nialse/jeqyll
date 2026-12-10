%IV = type { i32, i32, double, i64, i64, ptr, ptr }
%Input = type { ptr, i64, i32, i32, ptr, ptr, i64, i64, i64, i64, i64, i32, i1, i1, i1, i1, i1, i1, i1, i8, ptr, i64, i64, i32, ptr, ptr, i64 }
%InputFrame = type { i32, i32, i64, ptr, ptr }
%InputBuffer = type { ptr, i64, i64 }

@j_error = external global ptr
@j_parse_error_offset = external global i64
@j_parse_error_eof = external global i1
@j_parse_error_message = external global ptr
@j_parse_error_path = external global ptr
@in_scratch_data = internal global ptr null
@in_plan = internal global ptr null
@in_format = internal global ptr null
@in_format_flags = internal global i32 0
; Returned instead of a value when the reader has already written the next
; input, formatted, into the buffer given to j_input_format.
@j_input_formatted = global %IV zeroinitializer
; Stands for the output of a chunk a worker has read (see pipeline.ll).
@j_input_chunk = global %IV zeroinitializer
; Stands for a value docpar.ll combined in parallel (see docpar.ll); the
; combined value itself is in @j_input_docpar_value.
@j_input_docpar = global %IV zeroinitializer
@j_input_docpar_value = external global ptr
; Line feeds in the value docpar.ll last handled, or -1 (see dp_try_inner).
@j_input_docpar_lines = global i64 -1
declare i32 @j_docpar_try(ptr, i64, i64, ptr, i32, ptr)
@j_parse_newline = external global i1
@in_scratch_cap = internal global i64 0
@mtrt_errno_EINTR = external constant i32
@in_dash = private constant [2 x i8] c"-\00"
@in_stdin = private constant [8 x i8] c"<stdin>\00"
@in_io = private constant [16 x i8] c"Input I/O error\00"
@in_bom = private constant [14 x i8] c"Malformed BOM\00"
@in_unfinished = private constant [22 x i8] c"Unfinished JSON term\00\00"
@in_unfinished_seq = private constant [28 x i8] c"Unfinished JSON term at EOF\00"
@in_abandoned = private constant [33 x i8] c"Unfinished abandoned text at EOF\00"
@in_truncated = private constant [16 x i8] c"Truncated value\00"
@in_warning = private constant [27 x i8] c"jq: ignoring parse error: \00"
@in_resync = private constant [21 x i8] c" (need RS to resync)\00"
@in_eof = private constant [8 x i8] c" at EOF\00"
@in_at = private constant [10 x i8] c" at line \00"
@in_column = private constant [10 x i8] c", column \00"
@in_nl = private constant [2 x i8] c"\0A\00"
@in_literal = private constant [16 x i8] c"Invalid literal\00"
@in_number = private constant [24 x i8] c"Invalid numeric literal\00"
@in_array_element = private constant [32 x i8] c"Expected another array element\00\00"
@in_object_pair = private constant [33 x i8] c"Expected another key-value pair\00\00"
@in_separator = private constant [35 x i8] c"Expected separator between values\00\00"
@in_parts = private constant [41 x i8] c"Objects must consist of key:value pairs\00\00"
@in_keys = private constant [29 x i8] c"Object keys must be strings\00\00"
@in_nokey = private constant [31 x i8] c"Expected string key before ':'\00"
@in_novalue = private constant [26 x i8] c"Expected value before ','\00"
@in_colonoutside = private constant [29 x i8] c"':' not as part of an object\00"
@in_object_object = private constant [39 x i8] c"Expected string key after '{', not '{'\00"
@in_object_array = private constant [39 x i8] c"Expected string key after '{', not '['\00"
@in_comma_object = private constant [49 x i8] c"Expected string key after ',' in object, not '{'\00"
@in_comma_array = private constant [49 x i8] c"Expected string key after ',' in object, not '['\00"
@in_unmatched_array = private constant [15 x i8] c"Unmatched ']'\00\00"
@in_unmatched_object = private constant [15 x i8] c"Unmatched '}'\00\00"
@in_top_array = private constant [31 x i8] c"Unmatched ']' at the top-level\00"
@in_top_object = private constant [31 x i8] c"Unmatched '}' at the top-level\00"
@in_depth = private constant [33 x i8] c"Exceeds depth limit for parsing\00\00"
@ptstops = private constant [32 x i8] c"\00&\00\00\05\10\00\04\00\00\00(\00\00\00(\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"

declare ptr @j_alloc_permanent(i64)
declare ptr @j_null()
declare ptr @j_num(double)
declare ptr @j_str(ptr, i64)
declare ptr @j_cstr(ptr)
declare i64 @j_strlen(ptr)
declare i1 @j_is(ptr, ptr)
declare ptr @j_array()
declare void @j_push(ptr, ptr)
declare ptr @j_at(ptr, i64)
declare ptr @j_object()
declare void @j_put(ptr, ptr, ptr)
declare ptr @j_parse(ptr, i64, ptr)
declare ptr @j_parse_project(ptr, i64, ptr, ptr)
declare i64 @j_reformat(ptr, i64, i64, ptr, i32)
declare ptr @j_dump(ptr, i32)
declare void @j_fail(ptr)
declare void @j_copy(ptr, ptr, i64)
declare ptr @j_gc_value(ptr)
declare ptr @j_gc_copy(ptr, i64, ptr)
declare ptr @j_buffer_new()
declare void @j_buffer_append(ptr, ptr, i64)
declare void @j_buffer_byte(ptr, i8)
declare ptr @j_buffer_value(ptr)
declare i32 @j_utf8_next(ptr, i64, ptr)
declare i64 @j_utf8_put(ptr, i32)
declare i64 @read(i32, ptr, i64)
declare i64 @write(i32, ptr, i64)
declare i32 @open(ptr, i32, i32)
declare i32 @close(i32)
declare i32 @fstat(i32, ptr)
declare i64 @mmap(i64, i64, i32, i32, i32, i64)
declare i32 @munmap(i64, i64)
declare void @j_pipeline_start(ptr, i64)
declare void @j_pipeline_stop()
declare i64 @j_pipeline_chunk(i64, i64, ptr, ptr, ptr)
declare i1 @j_pipeline_is_worker()
declare void @j_pipeline_worker_next(ptr, ptr)
declare void @j_pipeline_worker_fail()
declare i1 @j_pipeline_worker_failed()
@j_pipeline_lines = external global i64
@j_pipeline_column = external global i64
declare i32 @madvise(i64, i64, i32)

define internal i64 @in_len(ptr %value) {
  %p = getelementptr %IV, ptr %value, i32 0, i32 3
  %n = load i64, ptr %p
  ret i64 %n
}

define internal ptr @in_data(ptr %value) {
  %p = getelementptr %IV, ptr %value, i32 0, i32 5
  %data = load ptr, ptr %p
  ret ptr %data
}

define internal i1 @in_flag(ptr %reader, i32 %mask) {
  %p = getelementptr %Input, ptr %reader, i32 0, i32 2
  %flags = load i32, ptr %p
  %bits = and i32 %flags, %mask
  %set = icmp ne i32 %bits, 0
  ret i1 %set
}

define void @j_input_defer(ptr %reader, i1 %defer) {
  %flagp = getelementptr %Input, ptr %reader, i32 0, i32 2
  %flags = load i32, ptr %flagp
  %base = and i32 %flags, -3
  %bit = select i1 %defer, i32 2, i32 0
  %next = or i32 %base, %bit
  store i32 %next, ptr %flagp
  ret void
}

define ptr @j_input_new(ptr %files, i32 %flags) {
  %reader = call ptr @j_alloc_permanent(i64 192)
  store ptr %files, ptr %reader
  %flagp = getelementptr %Input, ptr %reader, i32 0, i32 2
  store i32 %flags, ptr %flagp
  %fdp = getelementptr %Input, ptr %reader, i32 0, i32 3
  store i32 -1, ptr %fdp
  %name = call ptr @j_alloc_permanent(i64 48)
  store i32 4, ptr %name
  %namelen = getelementptr %IV, ptr %name, i32 0, i32 3
  store i64 7, ptr %namelen
  %namedata = getelementptr %IV, ptr %name, i32 0, i32 5
  store ptr @in_stdin, ptr %namedata
  %namep = getelementptr %Input, ptr %reader, i32 0, i32 4
  store ptr %name, ptr %namep
  %buffer = call ptr @j_alloc_permanent(i64 65536)
  %bufferp = getelementptr %Input, ptr %reader, i32 0, i32 5
  store ptr %buffer, ptr %bufferp
  %linep = getelementptr %Input, ptr %reader, i32 0, i32 8
  store i64 1, ptr %linep
  %lastp = getelementptr %Input, ptr %reader, i32 0, i32 10
  store i64 1, ptr %lastp
  ret ptr %reader
}

define ptr @j_input_name(ptr %reader) {
  %p = getelementptr %Input, ptr %reader, i32 0, i32 4
  %value = load ptr, ptr %p
  ret ptr %value
}

define i64 @j_input_line(ptr %reader) {
  %p = getelementptr %Input, ptr %reader, i32 0, i32 10
  %value = load i64, ptr %p
  ret i64 %value
}

define i32 @j_input_status(ptr %reader) {
  %p = getelementptr %Input, ptr %reader, i32 0, i32 11
  %value = load i32, ptr %p
  ret i32 %value
}

define internal void @in_io_error(ptr %reader) {
  %p = getelementptr %Input, ptr %reader, i32 0, i32 11
  store i32 2, ptr %p
  call void @j_fail(ptr @in_io)
  ret void
}

; Regular files are mapped whole, so a value never straddles a refill boundary.
; The mapping replaces the permanent refill buffer until the file is closed.
define internal void @in_map(ptr %reader, i32 %fd) {
entry:
  %record = alloca [16 x i64], align 8
  %status = call i32 @fstat(i32 %fd, ptr %record)
  %ok = icmp eq i32 %status, 0
  br i1 %ok, label %inspect, label %done
inspect:
  %modep = getelementptr i8, ptr %record, i64 24
  %mode = load i32, ptr %modep
  %type = and i32 %mode, 61440
  %regular = icmp eq i32 %type, 32768
  %sizep = getelementptr i8, ptr %record, i64 48
  %size = load i64, ptr %sizep
  %nonempty = icmp sgt i64 %size, 0
  %candidate = and i1 %regular, %nonempty
  br i1 %candidate, label %map, label %done
; The file is mapped over a zeroed reservation one page longer, so at least
; a page of zero bytes follows the data and parsers may read past the end.
map:
  %pageplus = add i64 %size, 4095
  %pages = and i64 %pageplus, -4096
  %reserve = add i64 %pages, 4096
  %area = call i64 @mmap(i64 0, i64 %reserve, i32 1, i32 34, i32 -1, i64 0)
  %areafailed = icmp slt i64 %area, 0
  br i1 %areafailed, label %done, label %overlay
overlay:
  %address = call i64 @mmap(i64 %area, i64 %size, i32 1, i32 18, i32 %fd, i64 0)
  %failed = icmp ne i64 %address, %area
  br i1 %failed, label %release, label %install
release:
  %released = call i32 @munmap(i64 %area, i64 %reserve)
  br label %done
install:
  %ignored = call i32 @madvise(i64 %address, i64 %size, i32 2)
  %bufferp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %savedp = getelementptr %Input, ptr %reader, i32 0, i32 25
  %mappedp = getelementptr %Input, ptr %reader, i32 0, i32 26
  %buffer = load ptr, ptr %bufferp
  store ptr %buffer, ptr %savedp
  %base = inttoptr i64 %address to ptr
  store ptr %base, ptr %bufferp
  store i64 %reserve, ptr %mappedp
  %posp = getelementptr %Input, ptr %reader, i32 0, i32 6
  store i64 0, ptr %posp
  %endp = getelementptr %Input, ptr %reader, i32 0, i32 7
  store i64 %size, ptr %endp
  %eofp = getelementptr %Input, ptr %reader, i32 0, i32 13
  store i1 true, ptr %eofp
  call void @j_pipeline_start(ptr %base, i64 %size)
  br label %done
done:
  ret void
}

define internal void @in_unmap(ptr %reader) {
entry:
  %mappedp = getelementptr %Input, ptr %reader, i32 0, i32 26
  %size = load i64, ptr %mappedp
  %mapped = icmp ne i64 %size, 0
  br i1 %mapped, label %release, label %done
release:
  call void @j_pipeline_stop()
  %bufferp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %savedp = getelementptr %Input, ptr %reader, i32 0, i32 25
  %base = load ptr, ptr %bufferp
  %address = ptrtoint ptr %base to i64
  %ignored = call i32 @munmap(i64 %address, i64 %size)
  %saved = load ptr, ptr %savedp
  store ptr %saved, ptr %bufferp
  store i64 0, ptr %mappedp
  %posp = getelementptr %Input, ptr %reader, i32 0, i32 6
  store i64 0, ptr %posp
  %endp = getelementptr %Input, ptr %reader, i32 0, i32 7
  store i64 0, ptr %endp
  br label %done
done:
  ret void
}

; Restricts top-level values read from mapped files to the members named by
; a projection plan (see project.ll); null parses every value in full.
; Top-level values from mapped files are written, formatted for output, into
; %buffer ({ ptr, i64, i64 }) and returned as @j_input_formatted when they
; can be; null turns this off. %flags: 1 for indented output.
define void @j_input_format(ptr %buffer, i32 %flags) {
  store ptr %buffer, ptr @in_format
  store i32 %flags, ptr @in_format_flags
  ret void
}

define void @j_input_project(ptr %plan) {
  store ptr %plan, ptr @in_plan
  ret void
}

define void @j_input_close(ptr %reader) {
entry:
  call void @in_unmap(ptr %reader)
  %fdp = getelementptr %Input, ptr %reader, i32 0, i32 3
  %fd = load i32, ptr %fdp
  store i32 -1, ptr %fdp
  %ownedp = getelementptr %Input, ptr %reader, i32 0, i32 18
  %owned = load i1, ptr %ownedp
  store i1 false, ptr %ownedp
  %valid = icmp sge i32 %fd, 0
  %ordinary = and i1 %owned, %valid
  br i1 %ordinary, label %close, label %done
close:
  %result = call i32 @close(i32 %fd)
  %bad = icmp slt i32 %result, 0
  br i1 %bad, label %error, label %done
error:
  %existing = call i32 @j_input_status(ptr %reader)
  %clean = icmp eq i32 %existing, 0
  br i1 %clean, label %report, label %done
report:
  call void @in_io_error(ptr %reader)
  br label %done
done:
  ret void
}

define internal i1 @in_open(ptr %reader) {
entry:
  %fdp = getelementptr %Input, ptr %reader, i32 0, i32 3
  %current = load i32, ptr %fdp
  %active = icmp sge i32 %current, 0
  br i1 %active, label %yes, label %begin
begin:
  %files = load ptr, ptr %reader
  %count = call i64 @in_len(ptr %files)
  %indexp = getelementptr %Input, ptr %reader, i32 0, i32 1
  %seenp = getelementptr %Input, ptr %reader, i32 0, i32 12
  br label %loop
loop:
  %index = load i64, ptr %indexp
  %empty = icmp eq i64 %count, 0
  %limit = select i1 %empty, i64 1, i64 %count
  %done = icmp uge i64 %index, %limit
  br i1 %done, label %no, label %file
file:
  %next = add i64 %index, 1
  store i64 %next, ptr %indexp
  br i1 %empty, label %stdin, label %named
named:
  %name = call ptr @j_at(ptr %files, i64 %index)
  %dash = call i1 @j_is(ptr %name, ptr @in_dash)
  br i1 %dash, label %stdin, label %path
stdin:
  %seen = load i1, ptr %seenp
  br i1 %seen, label %loop, label %stdinopen
stdinopen:
  store i1 true, ptr %seenp
  %stdname = call ptr @j_alloc_permanent(i64 48)
  store i32 4, ptr %stdname
  %sn = getelementptr %IV, ptr %stdname, i32 0, i32 3
  store i64 7, ptr %sn
  %sd = getelementptr %IV, ptr %stdname, i32 0, i32 5
  store ptr @in_stdin, ptr %sd
  br label %opened
path:
  %data = call ptr @in_data(ptr %name)
  %interrupted = load i32, ptr @mtrt_errno_EINTR
  %negative = sub i32 0, %interrupted
  br label %retry
retry:
  %fd = call i32 @open(ptr %data, i32 0, i32 0)
  %again = icmp eq i32 %fd, %negative
  br i1 %again, label %retry, label %check
check:
  %bad = icmp slt i32 %fd, 0
  br i1 %bad, label %error, label %opened
opened:
  %descriptor = phi i32 [ 0, %stdinopen ], [ %fd, %check ]
  %display = phi ptr [ %stdname, %stdinopen ], [ %name, %check ]
  %owned = phi i1 [ false, %stdinopen ], [ true, %check ]
  store i32 %descriptor, ptr %fdp
  %ownedp = getelementptr %Input, ptr %reader, i32 0, i32 18
  store i1 %owned, ptr %ownedp
  %np = getelementptr %Input, ptr %reader, i32 0, i32 4
  store ptr %display, ptr %np
  %posp = getelementptr %Input, ptr %reader, i32 0, i32 6
  store i64 0, ptr %posp
  %endp = getelementptr %Input, ptr %reader, i32 0, i32 7
  store i64 0, ptr %endp
  %linep = getelementptr %Input, ptr %reader, i32 0, i32 8
  store i64 1, ptr %linep
  %colp = getelementptr %Input, ptr %reader, i32 0, i32 9
  store i64 0, ptr %colp
  %lastp = getelementptr %Input, ptr %reader, i32 0, i32 10
  store i64 1, ptr %lastp
  %eofp = getelementptr %Input, ptr %reader, i32 0, i32 13
  store i1 false, ptr %eofp
  %seqp = getelementptr %Input, ptr %reader, i32 0, i32 16
  store i1 false, ptr %seqp
  %dirtyp = getelementptr %Input, ptr %reader, i32 0, i32 17
  store i1 false, ptr %dirtyp
  %bomp = getelementptr %Input, ptr %reader, i32 0, i32 19
  store i8 0, ptr %bomp
  call void @in_map(ptr %reader, i32 %descriptor)
  br label %yes
error:
  %enp = getelementptr %Input, ptr %reader, i32 0, i32 4
  store ptr %name, ptr %enp
  call void @in_io_error(ptr %reader)
  br label %no
yes:
  ret i1 true
no:
  ret i1 false
}

; Peeking never crosses a file boundary. Negative results distinguish EOF and I/O.
define internal i32 @in_peek(ptr %reader) {
entry:
  %posp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %endp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %position = load i64, ptr %posp
  %end = load i64, ptr %endp
  %bufferp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %buffer = load ptr, ptr %bufferp
  %available = icmp ult i64 %position, %end
  br i1 %available, label %byte, label %refill
byte:
  %p = getelementptr i8, ptr %buffer, i64 %position
  %c = load i8, ptr %p
  %wide = zext i8 %c to i32
  ret i32 %wide
refill:
  %eofp = getelementptr %Input, ptr %reader, i32 0, i32 13
  %eof = load i1, ptr %eofp
  br i1 %eof, label %endfile, label %beginread
beginread:
  %fdp = getelementptr %Input, ptr %reader, i32 0, i32 3
  %fd = load i32, ptr %fdp
  %interrupted = load i32, ptr @mtrt_errno_EINTR
  %negative32 = sub i32 0, %interrupted
  %negative = sext i32 %negative32 to i64
  br label %retry
retry:
  %count = call i64 @read(i32 %fd, ptr %buffer, i64 65536)
  %again = icmp eq i64 %count, %negative
  br i1 %again, label %retry, label %result
result:
  %bad = icmp slt i64 %count, 0
  br i1 %bad, label %error, label %emptycheck
emptycheck:
  %empty = icmp eq i64 %count, 0
  br i1 %empty, label %seteof, label %first
first:
  store i64 0, ptr %posp
  store i64 %count, ptr %endp
  %firstbyte = load i8, ptr %buffer
  %firstwide = zext i8 %firstbyte to i32
  ret i32 %firstwide
seteof:
  store i1 true, ptr %eofp
  br label %endfile
endfile:
  ret i32 -1
error:
  call void @in_io_error(ptr %reader)
  ret i32 -2
}

define internal void @in_take(ptr %reader, i32 %character) {
  %posp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %position = load i64, ptr %posp
  %next = add i64 %position, 1
  store i64 %next, ptr %posp
  %linep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %colp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %line = load i64, ptr %linep
  %column = load i64, ptr %colp
  %newline = icmp eq i32 %character, 10
  %inc = zext i1 %newline to i64
  %nextline = add i64 %line, %inc
  %colinc = add i64 %column, 1
  %nextcolumn = select i1 %newline, i64 0, i64 %colinc
  store i64 %nextline, ptr %linep
  store i64 %nextcolumn, ptr %colp
  ret void
}

define internal i1 @in_white(i32 %c) {
  switch i32 %c, label %no [ i32 32, label %yes i32 9, label %yes i32 10, label %yes i32 13, label %yes ]
yes:
  ret i1 true
no:
  ret i1 false
}

define internal i1 @in_boundary(i32 %c) {
  switch i32 %c, label %no [ i32 -1, label %yes i32 -2, label %yes i32 32, label %yes i32 9, label %yes i32 10, label %yes i32 13, label %yes i32 91, label %yes i32 93, label %yes i32 123, label %yes i32 125, label %yes i32 44, label %yes i32 58, label %yes i32 34, label %yes ]
yes:
  ret i1 true
no:
  ret i1 false
}

define internal ptr @in_frame(ptr %reader, i64 %index) {
  %p = getelementptr %Input, ptr %reader, i32 0, i32 20
  %frames = load ptr, ptr %p
  %frame = getelementptr %InputFrame, ptr %frames, i64 %index
  ret ptr %frame
}

define internal ptr @in_path(ptr %reader) {
entry:
  %path = call ptr @j_array()
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %depth = load i64, ptr %depthp
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %append ]
  %done = icmp uge i64 %i, %depth
  br i1 %done, label %finish, label %frame
frame:
  %f = call ptr @in_frame(ptr %reader, i64 %i)
  %kind = load i32, ptr %f
  %statep = getelementptr %InputFrame, ptr %f, i32 0, i32 1
  %state = load i32, ptr %statep
  %array = icmp eq i32 %kind, 5
  br i1 %array, label %index, label %key
index:
  %countp = getelementptr %InputFrame, ptr %f, i32 0, i32 2
  %count = load i64, ptr %countp
  %after = icmp eq i32 %state, 1
  %previous = sub i64 %count, 1
  %current = select i1 %after, i64 %previous, i64 %count
  %d = uitofp i64 %current to double
  %number = call ptr @j_num(double %d)
  br label %append
key:
  %keyp = getelementptr %InputFrame, ptr %f, i32 0, i32 3
  %oldkey = load ptr, ptr %keyp
  %valuephase = icmp uge i32 %state, 5
  %beforecomma = icmp ule i32 %state, 6
  %havekey = and i1 %valuephase, %beforecomma
  %null = call ptr @j_null()
  %keyvalue = select i1 %havekey, ptr %oldkey, ptr %null
  br label %append
append:
  %part = phi ptr [ %number, %index ], [ %keyvalue, %key ]
  call void @j_push(ptr %path, ptr %part)
  %next = add i64 %i, 1
  br label %loop
finish:
  ret ptr %path
}

define internal void @in_text(ptr %buffer, ptr %text) {
  %n = call i64 @j_strlen(ptr %text)
  call void @j_buffer_append(ptr %buffer, ptr %text, i64 %n)
  ret void
}

define internal void @in_integer(ptr %buffer, i64 %n) {
  %d = uitofp i64 %n to double
  %v = call ptr @j_num(double %d)
  %s = call ptr @j_dump(ptr %v, i32 0)
  %data = call ptr @in_data(ptr %s)
  %length = call i64 @in_len(ptr %s)
  call void @j_buffer_append(ptr %buffer, ptr %data, i64 %length)
  ret void
}

define internal void @in_error(ptr %reader, ptr %reason, i1 %eof, i64 %line, i64 %column) {
entry:
  %b = call ptr @j_buffer_new()
  call void @in_text(ptr %b, ptr %reason)
  br i1 %eof, label %eoftext, label %location
eoftext:
  call void @in_text(ptr %b, ptr @in_eof)
  br label %location
location:
  call void @in_text(ptr %b, ptr @in_at)
  call void @in_integer(ptr %b, i64 %line)
  call void @in_text(ptr %b, ptr @in_column)
  call void @in_integer(ptr %b, i64 %column)
  %error = call ptr @j_buffer_value(ptr %b)
  store ptr %error, ptr @j_error
  store ptr %reason, ptr @j_parse_error_message
  store i1 %eof, ptr @j_parse_error_eof
  %path = call ptr @in_path(ptr %reader)
  store ptr %path, ptr @j_parse_error_path
  %statusp = getelementptr %Input, ptr %reader, i32 0, i32 11
  store i32 5, ptr %statusp
  %lastp = getelementptr %Input, ptr %reader, i32 0, i32 10
  %contextline = call i64 @in_position_line(ptr %reader)
  store i64 %contextline, ptr %lastp
  ret void
}

define internal void @in_error_here(ptr %reader, ptr %reason, i1 %eof) {
  %lp = getelementptr %Input, ptr %reader, i32 0, i32 8
  %cp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %line = load i64, ptr %lp
  %column = load i64, ptr %cp
  call void @in_error(ptr %reader, ptr %reason, i1 %eof, i64 %line, i64 %column)
  ret void
}

define internal void @in_scratch_byte(i64 %index, i8 %byte) {
entry:
  %cap = load i64, ptr @in_scratch_cap
  %need = add i64 %index, 2
  %fits = icmp ule i64 %need, %cap
  br i1 %fits, label %store, label %grow
grow:
  %twice = shl i64 %cap, 1
  %small = icmp ult i64 %twice, 4096
  %mincap = select i1 %small, i64 4096, i64 %twice
  %larger = icmp ugt i64 %need, %mincap
  %newcap = select i1 %larger, i64 %need, i64 %mincap
  %newdata = call ptr @j_alloc_permanent(i64 %newcap)
  %olddata = load ptr, ptr @in_scratch_data
  call void @j_copy(ptr %newdata, ptr %olddata, i64 %index)
  store ptr %newdata, ptr @in_scratch_data
  store i64 %newcap, ptr @in_scratch_cap
  br label %store
store:
  %data = load ptr, ptr @in_scratch_data
  %slot = getelementptr i8, ptr %data, i64 %index
  store i8 %byte, ptr %slot
  ret void
}

; Only one scalar token is buffered. Container state is independent of byte chunks.
define internal ptr @in_token(ptr %reader) {
entry:
  %lp = getelementptr %Input, ptr %reader, i32 0, i32 8
  %cp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %startline = load i64, ptr %lp
  %startcolumn = load i64, ptr %cp
  %ptoff = alloca i64
  %ptcole = alloca ptr
  %ptclm = alloca ptr
  %ptclo = alloca i64
  %ptclef = alloca i1
  %ptclep = alloca ptr
  %first = call i32 @in_peek(ptr %reader)
  %quoted = icmp eq i32 %first, 34
  %sequence = call i1 @in_flag(ptr %reader, i32 512)
  br i1 %quoted, label %quoteopen, label %ptopen
ptopen:
  %ptfine = icmp sge i32 %first, 0
  br i1 %ptfine, label %ptgo, label %plain
ptgo:
  %ptposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %ptendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %ptbufp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %ptpos0 = load i64, ptr %ptposp
  %ptend = load i64, ptr %ptendp
  %ptbuf = load ptr, ptr %ptbufp
  br label %ptscan
ptscan:
  %ptx = phi i64 [ %ptpos0, %ptgo ], [ %ptxn, %ptadv ]
  %pthave = icmp ult i64 %ptx, %ptend
  br i1 %pthave, label %ptbyte, label %ptback
ptbyte:
  %ptq = getelementptr i8, ptr %ptbuf, i64 %ptx
  %ptb = load i8, ptr %ptq
  %ptgrp = lshr i8 %ptb, 3
  %ptgrpw = zext i8 %ptgrp to i64
  %ptrowp = getelementptr [32 x i8], ptr @ptstops, i64 0, i64 %ptgrpw
  %ptrow = load i8, ptr %ptrowp
  %ptbitn = and i8 %ptb, 7
  %ptmask = shl i8 1, %ptbitn
  %pthit = and i8 %ptrow, %ptmask
  %ptboundary = icmp ne i8 %pthit, 0
  %ptisrs = icmp eq i8 %ptb, 30
  %ptseqrs = and i1 %sequence, %ptisrs
  %ptstop = or i1 %ptboundary, %ptseqrs
  br i1 %ptstop, label %ptfin, label %ptadv
ptadv:
  %ptxn = add i64 %ptx, 1
  br label %ptscan
ptback:
  br label %plain
ptfin:
  %ptlen = sub i64 %ptx, %ptpos0
  %ptlenok = icmp ugt i64 %ptlen, 0
  br i1 %ptlenok, label %ptparse, label %ptback
ptparse:
  %ptLb = add i64 %ptlen, 1
  %ptL = select i1 %ptseqrs, i64 %ptlen, i64 %ptLb
  %ptole0 = load ptr, ptr @j_error
  store ptr %ptole0, ptr %ptcole
  %ptlm0 = load ptr, ptr @j_parse_error_message
  store ptr %ptlm0, ptr %ptclm
  %ptlo0 = load i64, ptr @j_parse_error_offset
  store i64 %ptlo0, ptr %ptclo
  %ptlef0 = load i1, ptr @j_parse_error_eof
  store i1 %ptlef0, ptr %ptclef
  %ptlep0 = load ptr, ptr @j_parse_error_path
  store ptr %ptlep0, ptr %ptclep
  %ptslice = getelementptr i8, ptr %ptbuf, i64 %ptpos0
  store i64 0, ptr %ptoff
  %ptval = call ptr @j_parse(ptr %ptslice, i64 %ptL, ptr %ptoff)
  %ptok = icmp ne ptr %ptval, null
  br i1 %ptok, label %ptusedcheck, label %ptbad
ptusedcheck:
  %ptused = load i64, ptr %ptoff
  %ptusedok = icmp eq i64 %ptused, %ptlen
  br i1 %ptusedok, label %ptrootcheck, label %ptbad
ptrootcheck:
  %ptdrootp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %ptdroot = load i64, ptr %ptdrootp
  %ptd0 = icmp eq i64 %ptdroot, 0
  %ptdcomma = icmp eq i8 %ptb, 44
  %ptdcolon = icmp eq i8 %ptb, 58
  %ptdarr = icmp eq i8 %ptb, 93
  %ptdobj = icmp eq i8 %ptb, 125
  %ptda = or i1 %ptdcomma, %ptdcolon
  %ptdb = or i1 %ptdarr, %ptdobj
  %ptdstruct = or i1 %ptda, %ptdb
  %ptrootbad = and i1 %ptd0, %ptdstruct
  br i1 %ptrootbad, label %ptbad, label %ptambig
ptambig:
  br i1 %sequence, label %ptambseq, label %ptaccept
ptambseq:
  %pttag = load i32, ptr %ptval
  %ptisnum = icmp eq i32 %pttag, 3
  %ptambcond = and i1 %ptisrs, %ptisnum
  br i1 %ptambcond, label %ptbad, label %ptaccept
ptaccept:
  %ptnpos = add i64 %ptpos0, %ptlen
  store i64 %ptnpos, ptr %ptposp
  %ptcolp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %ptcolv = load i64, ptr %ptcolp
  %ptcoln = add i64 %ptcolv, %ptlen
  store i64 %ptcoln, ptr %ptcolp
  ret ptr %ptval
ptbad:
  %ptle1 = load ptr, ptr %ptcole
  store ptr %ptle1, ptr @j_error
  %ptlm1 = load ptr, ptr %ptclm
  store ptr %ptlm1, ptr @j_parse_error_message
  %ptlo1 = load i64, ptr %ptclo
  store i64 %ptlo1, ptr @j_parse_error_offset
  %ptlef1 = load i1, ptr %ptclef
  store i1 %ptlef1, ptr @j_parse_error_eof
  %ptlep1 = load ptr, ptr %ptclep
  store ptr %ptlep1, ptr @j_parse_error_path
  br label %ptback
quoteopen:
  call void @in_take(ptr %reader, i32 34)
  %qposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %qendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %qbufp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %qpos0 = load i64, ptr %qposp
  %qend = load i64, ptr %qendp
  %qbuf = load ptr, ptr %qbufp
  br label %qfast
qfast:
  %qp = phi i64 [ %qpos0, %quoteopen ], [ %qpnext, %qfastnext ]
  %qmore = icmp ult i64 %qp, %qend
  br i1 %qmore, label %qfastbody, label %qfallback
qfastbody:
  %qptr = getelementptr i8, ptr %qbuf, i64 %qp
  %qc = load i8, ptr %qptr
  %qisquote = icmp eq i8 %qc, 34
  br i1 %qisquote, label %qfastdone, label %qfastcheck
qfastcheck:
  %qisslash = icmp eq i8 %qc, 92
  %qisspecial = icmp slt i8 %qc, 32
  %qslow = or i1 %qisslash, %qisspecial
  br i1 %qslow, label %qfallback, label %qfastnext
qfastnext:
  %qpnext = add i64 %qp, 1
  br label %qfast
qfastdone:
  %qnewpos = add i64 %qp, 1
  store i64 %qnewpos, ptr %qposp
  %qlen = sub i64 %qp, %qpos0
  %qcoladd = add i64 %qlen, 1
  %qoldcol = load i64, ptr %cp
  %qnewcol = add i64 %qoldcol, %qcoladd
  store i64 %qnewcol, ptr %cp
  %qstartptr = getelementptr i8, ptr %qbuf, i64 %qpos0
  %qval = call ptr @j_str(ptr %qstartptr, i64 %qlen)
  ret ptr %qval
qfallback:
  call void @in_scratch_byte(i64 0, i8 34)
  br label %string
string:
  %escaped = phi i1 [ false, %qfallback ], [ %nextescaped, %stringbyte ]
  %slen = phi i64 [ 1, %qfallback ], [ %nextslen, %stringbyte ]
  %sc = call i32 @in_peek(ptr %reader)
  %snegative = icmp slt i32 %sc, 0
  %srs = icmp eq i32 %sc, 30
  %sseparator = and i1 %sequence, %srs
  %sstop = or i1 %snegative, %sseparator
  br i1 %sstop, label %stringend, label %stringbyte
stringbyte:
  call void @in_take(ptr %reader, i32 %sc)
  %sbyte = trunc i32 %sc to i8
  call void @in_scratch_byte(i64 %slen, i8 %sbyte)
  %nextslen = add i64 %slen, 1
  %slash = icmp eq i32 %sc, 92
  %unescaped = xor i1 %escaped, true
  %nextescaped = and i1 %slash, %unescaped
  %quote = icmp eq i32 %sc, 34
  %closed = and i1 %quote, %unescaped
  br i1 %closed, label %stringclosed, label %string
stringclosed:
  br label %parse
stringend:
  %sio = icmp eq i32 %sc, -2
  br i1 %sio, label %failure, label %parse
plain:
  %plen = phi i64 [ 0, %ptopen ], [ %nextplen, %plainbyte ], [ 0, %ptback ]
  %pc = call i32 @in_peek(ptr %reader)
  %boundary = call i1 @in_boundary(i32 %pc)
  %prs = icmp eq i32 %pc, 30
  %pseparator = and i1 %sequence, %prs
  %pstop = or i1 %boundary, %pseparator
  br i1 %pstop, label %plainend, label %plainbyte
plainbyte:
  call void @in_take(ptr %reader, i32 %pc)
  %pbyte = trunc i32 %pc to i8
  call void @in_scratch_byte(i64 %plen, i8 %pbyte)
  %nextplen = add i64 %plen, 1
  br label %plain
plainend:
  %pio = icmp eq i32 %pc, -2
  br i1 %pio, label %failure, label %parse
parse:
  %terminator = phi i32 [ -3, %stringclosed ], [ %sc, %stringend ], [ %pc, %plainend ]
  %length = phi i64 [ %nextslen, %stringclosed ], [ %slen, %stringend ], [ %plen, %plainend ]
  %realend = icmp sge i32 %terminator, 0
  %notrs = icmp ne i32 %terminator, 30
  %appendend = and i1 %realend, %notrs
  br i1 %appendend, label %delimiter, label %parsevalue
delimiter:
  %delimiterbyte = trunc i32 %terminator to i8
  call void @in_scratch_byte(i64 %length, i8 %delimiterbyte)
  %delimtotal = add i64 %length, 1
  br label %parsevalue
parsevalue:
  %total = phi i64 [ %length, %parse ], [ %delimtotal, %delimiter ]
  call void @in_scratch_byte(i64 %total, i8 0)
  %data = load ptr, ptr @in_scratch_data
  %offset = alloca i64
  store i64 0, ptr %offset
  %prefixlength = call i64 @j_strlen(ptr %data)
  %embeddednul = icmp ult i64 %prefixlength, %length
  %leadingbyte = load i8, ptr %data
  %truefirst = icmp eq i8 %leadingbyte, 116
  %falsefirst = icmp eq i8 %leadingbyte, 102
  %nullfirst = icmp eq i8 %leadingbyte, 110
  %boolfirst = or i1 %truefirst, %falsefirst
  %literalfirst = or i1 %boolfirst, %nullfirst
  %numberfirst = xor i1 %literalfirst, true
  %unquoted = xor i1 %quoted, true
  %numbertoken = and i1 %numberfirst, %unquoted
  %prefixpresent = icmp ne i64 %prefixlength, 0
  %numberprefix = and i1 %numbertoken, %prefixpresent
  %nulnumber = and i1 %embeddednul, %numberprefix
  %parselength = select i1 %nulnumber, i64 %prefixlength, i64 %total
  %value = call ptr @j_parse(ptr %data, i64 %parselength, ptr %offset)
  %valid = icmp ne ptr %value, null
  br i1 %valid, label %complete, label %error
complete:
  %used = load i64, ptr %offset
  %expectedlength = select i1 %nulnumber, i64 %prefixlength, i64 %length
  %allused = icmp eq i64 %used, %expectedlength
  br i1 %allused, label %ambiguouscheck, label %trailing
trailing:
  %tag = load i32, ptr %value
  %numeric = icmp eq i32 %tag, 3
  %reason = select i1 %numeric, ptr @in_number, ptr @in_literal
  store ptr %reason, ptr @j_parse_error_message
  store i64 %total, ptr @j_parse_error_offset
  %trailingeof = icmp eq i32 %terminator, -1
  store i1 %trailingeof, ptr @j_parse_error_eof
  br label %error
ambiguouscheck:
  %valuetag = load i32, ptr %value
  %isnumber = icmp eq i32 %valuetag, 3
  %recordend = icmp eq i32 %terminator, 30
  %fileend = icmp eq i32 %terminator, -1
  %undelimited = or i1 %recordend, %fileend
  %ambiguous0 = and i1 %isnumber, %undelimited
  %ambiguous = and i1 %sequence, %ambiguous0
  br i1 %ambiguous, label %numbererror, label %success
numbererror:
  %causep = getelementptr %Input, ptr %reader, i32 0, i32 23
  %numberdepthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %numberdepth = load i64, ptr %numberdepthp
  %topnumber = icmp eq i64 %numberdepth, 0
  %numbercause = select i1 %topnumber, i32 1, i32 3
  store i32 %numbercause, ptr %causep
  call void @in_error_here(ptr %reader, ptr @in_abandoned, i1 false)
  ret ptr null
success:
  %successdepthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %successdepth = load i64, ptr %successdepthp
  %successroot = icmp eq i64 %successdepth, 0
  %plainroot = and i1 %successroot, %unquoted
  br i1 %plainroot, label %rootterminator, label %successvalue
rootterminator:
  switch i32 %terminator, label %successvalue [i32 44, label %rootcomma i32 58, label %rootcolon i32 93, label %rootarray i32 125, label %rootobject]
rootcomma:
  br label %rooterror
rootcolon:
  br label %rooterror
rootarray:
  br label %rooterror
rootobject:
  br label %rooterror
rooterror:
  %rootreason = phi ptr [@in_novalue, %rootcomma], [@in_nokey, %rootcolon], [@in_unmatched_array, %rootarray], [@in_unmatched_object, %rootobject]
  call void @in_take(ptr %reader, i32 %terminator)
  call void @in_error_here(ptr %reader, ptr %rootreason, i1 false)
  ret ptr null
successvalue:
  ret ptr %value
error:
  %message = load ptr, ptr @j_parse_error_message
  %errorpos = load i64, ptr @j_parse_error_offset
  %eof = load i1, ptr @j_parse_error_eof
  %past = icmp ugt i64 %errorpos, %total
  %bound = select i1 %past, i64 %total, i64 %errorpos
  br label %locate
locate:
  %i = phi i64 [ 0, %error ], [ %next, %locatebyte ]
  %line = phi i64 [ %startline, %error ], [ %nextline, %locatebyte ]
  %column = phi i64 [ %startcolumn, %error ], [ %nextcolumn, %locatebyte ]
  %done = icmp uge i64 %i, %bound
  br i1 %done, label %report, label %locatebyte
locatebyte:
  %p = getelementptr i8, ptr %data, i64 %i
  %c = load i8, ptr %p
  %lf = icmp eq i8 %c, 10
  %inc = zext i1 %lf to i64
  %nextline = add i64 %line, %inc
  %colinc = add i64 %column, 1
  %nextcolumn = select i1 %lf, i64 0, i64 %colinc
  %next = add i64 %i, 1
  br label %locate
report:
  %plainfailure = xor i1 %quoted, true
  %consumable = icmp sge i32 %terminator, 0
  %ordinaryend = and i1 %consumable, %notrs
  %consumeend = and i1 %plainfailure, %ordinaryend
  br i1 %consumeend, label %consumefailureend, label %reporterror
consumefailureend:
  call void @in_take(ptr %reader, i32 %terminator)
  br label %reporterror
reporterror:
  %errorrecord = icmp eq i32 %terminator, 30
  %truncatedrecord = and i1 %sequence, %errorrecord
  %errorcause = select i1 %truncatedrecord, i32 3, i32 0
  %errorcausep = getelementptr %Input, ptr %reader, i32 0, i32 23
  store i32 %errorcause, ptr %errorcausep
  call void @in_error(ptr %reader, ptr %message, i1 %eof, i64 %line, i64 %column)
  ret ptr null
failure:
  ret ptr null
}

define internal void @in_push_frame(ptr %reader, i32 %kind) {
entry:
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %capp = getelementptr %Input, ptr %reader, i32 0, i32 22
  %framesp = getelementptr %Input, ptr %reader, i32 0, i32 20
  %depth = load i64, ptr %depthp
  %capacity = load i64, ptr %capp
  %full = icmp uge i64 %depth, %capacity
  br i1 %full, label %grow, label %frame
grow:
  %twice = mul i64 %capacity, 2
  %small = icmp ult i64 %twice, 32
  %newcapacity = select i1 %small, i64 32, i64 %twice
  %bytes = mul i64 %newcapacity, 32
  %newframes = call ptr @j_alloc_permanent(i64 %bytes)
  %oldframes = load ptr, ptr %framesp
  %used = mul i64 %depth, 32
  call void @j_copy(ptr %newframes, ptr %oldframes, i64 %used)
  store ptr %newframes, ptr %framesp
  store i64 %newcapacity, ptr %capp
  br label %frame
frame:
  %f = call ptr @in_frame(ptr %reader, i64 %depth)
  store i32 %kind, ptr %f
  %array = icmp eq i32 %kind, 5
  %state = select i1 %array, i32 0, i32 3
  %sp = getelementptr %InputFrame, ptr %f, i32 0, i32 1
  store i32 %state, ptr %sp
  %np = getelementptr %InputFrame, ptr %f, i32 0, i32 2
  store i64 0, ptr %np
  %kp = getelementptr %InputFrame, ptr %f, i32 0, i32 3
  store ptr null, ptr %kp
  %vp = getelementptr %InputFrame, ptr %f, i32 0, i32 4
  %stream = call i1 @in_flag(ptr %reader, i32 1024)
  br i1 %stream, label %empty, label %newvalue
newvalue:
  br i1 %array, label %arrayvalue, label %objectvalue
arrayvalue:
  %av = call ptr @j_array()
  br label %storevalue
objectvalue:
  %ov = call ptr @j_object()
  br label %storevalue
empty:
  br label %storevalue
storevalue:
  %v = phi ptr [ %av, %arrayvalue ], [ %ov, %objectvalue ], [ null, %empty ]
  store ptr %v, ptr %vp
  %next = add i64 %depth, 1
  store i64 %next, ptr %depthp
  ret void
}

define internal void @in_commit(ptr %reader, ptr %value) {
entry:
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %depth = load i64, ptr %depthp
  %root = icmp eq i64 %depth, 0
  br i1 %root, label %done, label %parent
parent:
  %index = sub i64 %depth, 1
  %f = call ptr @in_frame(ptr %reader, i64 %index)
  %kind = load i32, ptr %f
  %array = icmp eq i32 %kind, 5
  %parentstatep = getelementptr %InputFrame, ptr %f, i32 0, i32 1
  %parentstate = load i32, ptr %parentstatep
  %firstkey = icmp eq i32 %parentstate, 3
  %nextkey = icmp eq i32 %parentstate, 7
  %keypending = or i1 %firstkey, %nextkey
  br i1 %keypending, label %savekey, label %commit
savekey:
  %savedkeyp = getelementptr %InputFrame, ptr %f, i32 0, i32 3
  store ptr %value, ptr %savedkeyp
  store i32 4, ptr %parentstatep
  br label %done
commit:
  %stream = call i1 @in_flag(ptr %reader, i32 1024)
  br i1 %stream, label %advance, label %append
append:
  %vp = getelementptr %InputFrame, ptr %f, i32 0, i32 4
  %container = load ptr, ptr %vp
  br i1 %array, label %arrayappend, label %objectappend
arrayappend:
  call void @j_push(ptr %container, ptr %value)
  br label %advance
objectappend:
  %kp = getelementptr %InputFrame, ptr %f, i32 0, i32 3
  %key = load ptr, ptr %kp
  call void @j_put(ptr %container, ptr %key, ptr %value)
  br label %advance
advance:
  %np = getelementptr %InputFrame, ptr %f, i32 0, i32 2
  %n = load i64, ptr %np
  %next = add i64 %n, 1
  store i64 %next, ptr %np
  %sp = getelementptr %InputFrame, ptr %f, i32 0, i32 1
  %state = select i1 %array, i32 1, i32 6
  store i32 %state, ptr %sp
  br label %done
done:
  ret void
}

define internal void @in_write(ptr %data, i64 %length) {
entry:
  %interrupted = load i32, ptr @mtrt_errno_EINTR
  %negative32 = sub i32 0, %interrupted
  %negative = sext i32 %negative32 to i64
  br label %loop
loop:
  %used = phi i64 [ 0, %entry ], [ %used, %retry ], [ %next, %advance ]
  %done = icmp uge i64 %used, %length
  br i1 %done, label %finish, label %send
send:
  %p = getelementptr i8, ptr %data, i64 %used
  %remaining = sub i64 %length, %used
  %n = call i64 @write(i32 2, ptr %p, i64 %remaining)
  %again = icmp eq i64 %n, %negative
  br i1 %again, label %retry, label %check
retry:
  br label %loop
check:
  %bad = icmp sle i64 %n, 0
  br i1 %bad, label %finish, label %advance
advance:
  %next = add i64 %used, %n
  br label %loop
finish:
  ret void
}

; Record separators recover damaged sequence records without retaining their bytes.
define internal i1 @in_seq_recover(ptr %reader) {
entry:
  %causep = getelementptr %Input, ptr %reader, i32 0, i32 23
  %cause = load i32, ptr %causep
  %original = load ptr, ptr @j_error
  %originaleof = load i1, ptr @j_parse_error_eof
  %originalreason = load ptr, ptr @j_parse_error_message
  %hasreason = icmp ne ptr %originalreason, null
  %safereason = select i1 %hasreason, ptr %originalreason, ptr @in_unfinished
  %reasonvalue = call ptr @j_cstr(ptr %safereason)
  %numericerror = call i1 @j_is(ptr %reasonvalue, ptr @in_number)
  %literalerror = call i1 @j_is(ptr %reasonvalue, ptr @in_literal)
  %tokenerror = or i1 %numericerror, %literalerror
  %preserve = and i1 %originaleof, %tokenerror
  %hasoriginal = icmp ne ptr %original, null
  %plaincause = icmp eq i32 %cause, 0
  %direct = and i1 %hasoriginal, %plaincause
  br i1 %direct, label %existingerror, label %scan
existingerror:
  br i1 %originaleof, label %reset, label %resynchint
resynchint:
  %hintbuffer = call ptr @j_buffer_new()
  %originaldata = call ptr @in_data(ptr %original)
  %originallength = call i64 @in_len(ptr %original)
  call void @j_buffer_append(ptr %hintbuffer, ptr %originaldata, i64 %originallength)
  call void @in_text(ptr %hintbuffer, ptr @in_resync)
  %hintmessage = call ptr @j_buffer_value(ptr %hintbuffer)
  store ptr %hintmessage, ptr @j_error
  br label %reset
scan:
  %c = call i32 @in_peek(ptr %reader)
  %end = icmp slt i32 %c, 0
  br i1 %end, label %eof, label %character
character:
  call void @in_take(ptr %reader, i32 %c)
  %rs = icmp eq i32 %c, 30
  br i1 %rs, label %separator, label %scan
separator:
  %seqp = getelementptr %Input, ptr %reader, i32 0, i32 16
  store i1 true, ptr %seqp
  br label %report
eof:
  %io = icmp eq i32 %c, -2
  br i1 %io, label %ioerror, label %eofreason
eofreason:
  %abandoned = icmp ne i32 %cause, 0
  %endreason = select i1 %abandoned, ptr @in_abandoned, ptr @in_unfinished_seq
  br label %report
report:
  %reason = phi ptr [ @in_truncated, %separator ], [ %endreason, %eofreason ]
  br i1 %preserve, label %reset, label %replace
replace:
  call void @in_error_here(ptr %reader, ptr %reason, i1 false)
  br label %reset
reset:
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  store i64 0, ptr %depthp
  %defer = call i1 @in_flag(ptr %reader, i32 2)
  br i1 %defer, label %failed, label %warning
warning:
  %message = load ptr, ptr @j_error
  %data = call ptr @in_data(ptr %message)
  %length = call i64 @in_len(ptr %message)
  call void @in_write(ptr @in_warning, i64 26)
  call void @in_write(ptr %data, i64 %length)
  call void @in_write(ptr @in_nl, i64 1)
  store ptr null, ptr @j_error
  %statusp = getelementptr %Input, ptr %reader, i32 0, i32 11
  store i32 0, ptr %statusp
  ret i1 false
ioerror:
  call void @j_input_close(ptr %reader)
  br label %failed
failed:
  ret i1 true
}

define internal i1 @in_stream_finish(ptr %reader) {
entry:
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %depth = load i64, ptr %depthp
  %index = sub i64 %depth, 1
  %frame = call ptr @in_frame(ptr %reader, i64 %index)
  %kind = load i32, ptr %frame
  %array = icmp eq i32 %kind, 5
  %close = select i1 %array, i32 93, i32 125
  br label %space
space:
  %c = call i32 @in_peek(ptr %reader)
  %white = call i1 @in_white(i32 %c)
  br i1 %white, label %skip, label %check
skip:
  call void @in_take(ptr %reader, i32 %c)
  br label %space
check:
  %comma = icmp eq i32 %c, 44
  %closing = icmp eq i32 %c, %close
  %valid = or i1 %comma, %closing
  br i1 %valid, label %done, label %eofcheck
done:
  ret i1 true
eofcheck:
  %eof = icmp eq i32 %c, -1
  br i1 %eof, label %unfinished, label %recordcheck
unfinished:
  call void @in_error_here(ptr %reader, ptr @in_unfinished, i1 true)
  ret i1 false
recordcheck:
  %sequence = call i1 @in_flag(ptr %reader, i32 512)
  %rs = icmp eq i32 %c, 30
  %record = and i1 %sequence, %rs
  br i1 %record, label %failed, label %tokencheck
tokencheck:
  %boundary = call i1 @in_boundary(i32 %c)
  %quote = icmp eq i32 %c, 34
  %plain = xor i1 %boundary, true
  %token = or i1 %plain, %quote
  br i1 %token, label %parse, label %delimiter
parse:
  %extra = call ptr @in_token(ptr %reader)
  %invalid = icmp eq ptr %extra, null
  br i1 %invalid, label %failed, label %parsed
parsed:
  br i1 %quote, label %separator, label %delimiter
delimiter:
  %end = call i32 @in_peek(ptr %reader)
  %hasend = icmp sge i32 %end, 0
  br i1 %hasend, label %consume, label %separator
consume:
  call void @in_take(ptr %reader, i32 %end)
  br label %separator
separator:
  call void @in_error_here(ptr %reader, ptr @in_separator, i1 false)
  br label %failed
failed:
  ret i1 false
}

define internal ptr @in_json(ptr %reader) {
entry:
  %stream = call i1 @in_flag(ptr %reader, i32 1024)
  %sequence = call i1 @in_flag(ptr %reader, i32 512)
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %causep = getelementptr %Input, ptr %reader, i32 0, i32 23
  %ndoff = alloca i64
  %dpoff = alloca i64
  %ndole = alloca ptr
  %ndolm = alloca ptr
  %ndolo = alloca i64
  %ndolef = alloca i1
  %ndolep = alloca ptr
  br label %loop
loop:
  store i32 0, ptr %causep
  %active = call i1 @in_open(ptr %reader)
  br i1 %active, label %read, label %finish
read:
  %c = call i32 @in_peek(ptr %reader)
  %io = icmp eq i32 %c, -2
  br i1 %io, label %ioerror, label %bomcheck
bomcheck:
  %bomp = getelementptr %Input, ptr %reader, i32 0, i32 19
  %bomposition = load i8, ptr %bomp
  %bomdone = icmp uge i8 %bomposition, 3
  %bomeof = icmp eq i32 %c, -1
  %bypassbom = or i1 %bomdone, %bomeof
  br i1 %bypassbom, label %prefixcheck, label %bombyte
bombyte:
  %bomfirst = icmp eq i8 %bomposition, 0
  %bomsecond = icmp eq i8 %bomposition, 1
  %bomtail = select i1 %bomsecond, i32 187, i32 191
  %expectedbom = select i1 %bomfirst, i32 239, i32 %bomtail
  %bombmatch = icmp eq i32 %c, %expectedbom
  br i1 %bombmatch, label %bomadvance, label %bommismatch
bomadvance:
  %bomposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %byteposition = load i64, ptr %bomposp
  %nextbyte = add i64 %byteposition, 1
  store i64 %nextbyte, ptr %bomposp
  %nextbom = add i8 %bomposition, 1
  store i8 %nextbom, ptr %bomp
  br label %loop
bommismatch:
  store i8 3, ptr %bomp
  %ignorebom = or i1 %bomfirst, %sequence
  br i1 %ignorebom, label %prefixcheck, label %bomerror
bomerror:
  call void @j_fail(ptr @in_bom)
  store ptr @in_bom, ptr @j_parse_error_message
  store i1 false, ptr @j_parse_error_eof
  %bompath = call ptr @j_array()
  store ptr %bompath, ptr @j_parse_error_path
  %bomstatusp = getelementptr %Input, ptr %reader, i32 0, i32 11
  store i32 5, ptr %bomstatusp
  br label %problem
prefixcheck:
  %depth = load i64, ptr %depthp
  %seqp = getelementptr %Input, ptr %reader, i32 0, i32 16
  %started = load i1, ptr %seqp
  %notstarted = xor i1 %started, true
  %preamble = and i1 %sequence, %notstarted
  br i1 %preamble, label %prefix, label %endcheck
prefix:
  %prefixend = icmp eq i32 %c, -1
  br i1 %prefixend, label %prefixeof, label %prefixbyte
prefixbyte:
  call void @in_take(ptr %reader, i32 %c)
  %prefixrs = icmp eq i32 %c, 30
  br i1 %prefixrs, label %prefixstart, label %prefixdirty
prefixstart:
  store i1 true, ptr %seqp
  br label %loop
prefixdirty:
  %white = call i1 @in_white(i32 %c)
  %dirty = xor i1 %white, true
  %dirtyp = getelementptr %Input, ptr %reader, i32 0, i32 17
  %olddirty = load i1, ptr %dirtyp
  %newdirty = or i1 %olddirty, %dirty
  store i1 %newdirty, ptr %dirtyp
  br label %loop
prefixeof:
  %eofdirtyp = getelementptr %Input, ptr %reader, i32 0, i32 17
  %eofdirty = load i1, ptr %eofdirtyp
  br i1 %eofdirty, label %abandoned, label %nextfile
abandoned:
  store i32 2, ptr %causep
  store i1 false, ptr %eofdirtyp
  br label %problem
endcheck:
  %eof = icmp eq i32 %c, -1
  br i1 %eof, label %endfile, label %spacecheck
endfile:
  %incomplete = icmp ne i64 %depth, 0
  br i1 %incomplete, label %unfinished, label %chunkend
chunkend:
  %ceworker = call i1 @j_pipeline_is_worker()
  br i1 %ceworker, label %cenext, label %nextfile
cenext:
  %ceposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %ceendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  call void @j_pipeline_worker_next(ptr %ceposp, ptr %ceendp)
  br label %loop
unfinished:
  call void @in_error_here(ptr %reader, ptr @in_unfinished, i1 true)
  br label %problem
nextfile:
  call void @j_input_close(ptr %reader)
  %closestatus = call i32 @j_input_status(ptr %reader)
  %closefailed = icmp ne i32 %closestatus, 0
  br i1 %closefailed, label %finish, label %loop
spacecheck:
  %whitespace = call i1 @in_white(i32 %c)
  br i1 %whitespace, label %skip, label %recordcheck
skip:
  %skposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %skendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %skbufp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %skpos0 = load i64, ptr %skposp
  %skendv = load i64, ptr %skendp
  %skbufv = load ptr, ptr %skbufp
  br label %skscan
skscan:
  %ski = phi i64 [ %skpos0, %skip ], [ %skn, %skadv ]
  %sknl = phi i64 [ 0, %skip ], [ %sknln, %skadv ]
  %sklast = phi i64 [ 0, %skip ], [ %sklastn, %skadv ]
  %skhave = icmp ult i64 %ski, %skendv
  br i1 %skhave, label %skbyte, label %skcendall
skbyte:
  %skq = getelementptr i8, ptr %skbufv, i64 %ski
  %skb = load i8, ptr %skq
  %skn = add i64 %ski, 1
  %skb10 = icmp eq i8 %skb, 10
  br i1 %skb10, label %skc1, label %skc2
skc1:
  %sknl1 = add i64 %sknl, 1
  br label %skadv
skc2:
  %sksp = icmp eq i8 %skb, 32
  %sktab = icmp eq i8 %skb, 9
  %skcr = icmp eq i8 %skb, 13
  %skwsa = or i1 %sksp, %sktab
  %skws = or i1 %skwsa, %skcr
  br i1 %skws, label %skadv, label %skcend
skadv:
  %sknln = phi i64 [ %sknl1, %skc1 ], [ %sknl, %skc2 ]
  %sklastn = phi i64 [ %ski, %skc1 ], [ %sklast, %skc2 ]
  br label %skscan
skcend:
  %skpf1 = phi i64 [ %ski, %skc2 ]
  store i64 %skpf1, ptr %skposp
  %sklinep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %sklinev = load i64, ptr %sklinep
  %sklinen = add i64 %sklinev, %sknl
  store i64 %sklinen, ptr %sklinep
  %skcolp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %skcolv = load i64, ptr %skcolp
  %sknl2 = icmp ne i64 %sknl, 0
  %skcolnl = sub i64 %skpf1, %sklast
  %skcolnl2 = sub i64 %skcolnl, 1
  %skcolrun = sub i64 %skpf1, %skpos0
  %skcolplain = add i64 %skcolv, %skcolrun
  %skcoln = select i1 %sknl2, i64 %skcolnl2, i64 %skcolplain
  store i64 %skcoln, ptr %skcolp
  br label %loop
skcendall:
  %skpf2 = add i64 %skendv, 0
  store i64 %skpf2, ptr %skposp
  %sklinep2 = getelementptr %Input, ptr %reader, i32 0, i32 8
  %sklinev2 = load i64, ptr %sklinep2
  %sklinen2 = add i64 %sklinev2, %sknl
  store i64 %sklinen2, ptr %sklinep2
  %skcolp2 = getelementptr %Input, ptr %reader, i32 0, i32 9
  %skcolv2 = load i64, ptr %skcolp2
  %sknl3 = icmp ne i64 %sknl, 0
  %skcolnl3 = sub i64 %skendv, %sklast
  %skcolnl4 = sub i64 %skcolnl3, 1
  %skcolrun3 = sub i64 %skendv, %skpos0
  %skcolplain2 = add i64 %skcolv2, %skcolrun3
  %skcoln2 = select i1 %sknl3, i64 %skcolnl4, i64 %skcolplain2
  store i64 %skcoln2, ptr %skcolp2
  br label %loop
skipone:
  call void @in_take(ptr %reader, i32 %c)
  br label %loop
recordcheck:
  %rs = icmp eq i32 %c, 30
  %recordsep = and i1 %sequence, %rs
  br i1 %recordsep, label %record, label %statecheck
record:
  %inside = icmp ne i64 %depth, 0
  br i1 %inside, label %problem, label %skipone
statecheck:
  %top = icmp eq i64 %depth, 0
  %ndnoseq = xor i1 %sequence, true
  %ndnostream = xor i1 %stream, true
  %ndmode = and i1 %ndnoseq, %ndnostream
  %ndtry = and i1 %top, %ndmode
  br i1 %ndtry, label %mdcheck, label %nddecide
nddecide:
  br i1 %top, label %value, label %state
mdcheck:
  %mdsizep = getelementptr %Input, ptr %reader, i32 0, i32 26
  %mdsize = load i64, ptr %mdsizep
  %mdmapped = icmp ne i64 %mdsize, 0
  br i1 %mdmapped, label %mdchunkcheck, label %ndline
; Parallel reading (see pipeline.ll): a worker that has given its chunk up
; skips to the chunk end; the reading process takes a chunk a worker has
; read whole.
mdchunkcheck:
  %mcposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %mcendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %mcpos = load i64, ptr %mcposp
  %mcworker = call i1 @j_pipeline_is_worker()
  br i1 %mcworker, label %mcworkercheck, label %mcreader
mcworkercheck:
  %mcfailed = call i1 @j_pipeline_worker_failed()
  br i1 %mcfailed, label %mcabandon, label %mdparse
mcabandon:
  %mcend = load i64, ptr %mcendp
  store i64 %mcend, ptr %mcposp
  br label %loop
mcreader:
  %mcrlinep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %mcrline = load i64, ptr %mcrlinep
  %mcbomp = getelementptr %Input, ptr %reader, i32 0, i32 19
  %mcchunk = call i64 @j_pipeline_chunk(i64 %mcpos, i64 %mcrline, ptr %mcposp, ptr %mcendp, ptr %mcbomp)
  %mctaken = icmp sge i64 %mcchunk, 0
  br i1 %mctaken, label %mctake, label %mcnew
mcnew:
  %mcisworker = icmp eq i64 %mcchunk, -2
  br i1 %mcisworker, label %loop, label %mdparse
mctake:
  store i64 %mcchunk, ptr %mcposp
  %mclines = load i64, ptr @j_pipeline_lines
  %mclinep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %mccolp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %mcline = load i64, ptr %mclinep
  %mcnewline = add i64 %mcline, %mclines
  store i64 %mcnewline, ptr %mclinep
  %mchaslines = icmp ne i64 %mclines, 0
  %mctailcol = load i64, ptr @j_pipeline_column
  %mcoldcol = load i64, ptr %mccolp
  %mcspan = sub i64 %mcchunk, %mcpos
  %mcplaincol = add i64 %mcoldcol, %mcspan
  %mcnewcol = select i1 %mchaslines, i64 %mctailcol, i64 %mcplaincol
  store i64 %mcnewcol, ptr %mccolp
  br label %nddone
mdparse:
  %mdposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %mdendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %mdbufp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %mdpos = load i64, ptr %mdposp
  %mdend = load i64, ptr %mdendp
  %mdbuf = load ptr, ptr %mdbufp
  %mde0 = load ptr, ptr @j_error
  store ptr %mde0, ptr %ndole
  %mdm0 = load ptr, ptr @j_parse_error_message
  store ptr %mdm0, ptr %ndolm
  %mdo0 = load i64, ptr @j_parse_error_offset
  store i64 %mdo0, ptr %ndolo
  %mdf0 = load i1, ptr @j_parse_error_eof
  store i1 %mdf0, ptr %ndolef
  %mdp0 = load ptr, ptr @j_parse_error_path
  store ptr %mdp0, ptr %ndolep
  %mdslice = getelementptr i8, ptr %mdbuf, i64 %mdpos
  %mdlen = sub i64 %mdend, %mdpos
  store i1 false, ptr @j_parse_newline
  %mdformat = load ptr, ptr @in_format
  %mdformatting = icmp ne ptr %mdformat, null
  br label %mdocpar
mdocpar:
  %mdfflags0 = load i32, ptr @in_format_flags
  %dpcode = call i32 @j_docpar_try(ptr %mdbuf, i64 %mdend, i64 %mdpos, ptr %mdformat, i32 %mdfflags0, ptr %dpoff)
  %dpvalue = icmp eq i32 %dpcode, 2
  br i1 %dpvalue, label %mdvalue, label %dpfmtcheck
dpfmtcheck:
  %dpfmt = icmp eq i32 %dpcode, 1
  br i1 %dpfmt, label %mdformatted2, label %mdmodecheck
mdmodecheck:
  br i1 %mdformatting, label %mdtryformat, label %mdplancheck
mdvalue:
  %dpused = load i64, ptr %dpoff
  %dprel = sub i64 %dpused, %mdpos
  store i64 %dprel, ptr %ndoff
  br label %mdgot
mdformatted2:
  %dpused2 = load i64, ptr %dpoff
  %dprel2 = sub i64 %dpused2, %mdpos
  store i64 %dprel2, ptr %ndoff
  br label %mdgot
mdtryformat:
  %mdflenp = getelementptr { ptr, i64, i64 }, ptr %mdformat, i32 0, i32 1
  store i64 0, ptr %mdflenp
  %mdfflags = load i32, ptr @in_format_flags
  %mdfused = call i64 @j_reformat(ptr %mdslice, i64 %mdlen, i64 0, ptr %mdformat, i32 %mdfflags)
  %mdfok = icmp sge i64 %mdfused, 0
  br i1 %mdfok, label %mdformatted, label %mdformatfail
mdformatted:
  store i64 %mdfused, ptr %ndoff
  br label %mdgot
mdformatfail:
  store i64 0, ptr %mdflenp
  store i1 false, ptr @j_parse_newline
  br label %mdplancheck
mdplancheck:
  %mdplan = load ptr, ptr @in_plan
  %mdplanned = icmp ne ptr %mdplan, null
  br i1 %mdplanned, label %mdproject, label %mdfull
mdproject:
  store i64 0, ptr %ndoff
  %mdpval = call ptr @j_parse_project(ptr %mdslice, i64 %mdlen, ptr %ndoff, ptr %mdplan)
  %mdpok = icmp ne ptr %mdpval, null
  br i1 %mdpok, label %mdgot, label %mdprojectfail
mdprojectfail:
  %mdpe = load ptr, ptr %ndole
  store ptr %mdpe, ptr @j_error
  br label %mdfull
mdfull:
  store i64 0, ptr %ndoff
  %mdfval = call ptr @j_parse(ptr %mdslice, i64 %mdlen, ptr %ndoff)
  br label %mdgot
mdgot:
  %mdval = phi ptr [ %mdpval, %mdproject ], [ %mdfval, %mdfull ], [ @j_input_formatted, %mdformatted ], [ @j_input_formatted, %mdformatted2 ], [ @j_input_docpar, %mdvalue ]
  %mdok = icmp ne ptr %mdval, null
  br i1 %mdok, label %mdused, label %ndrestore
mdused:
  %mdcount = load i64, ptr %ndoff
  %mdnonzero = icmp ugt i64 %mdcount, 0
  %mdwithin = icmp ule i64 %mdcount, %mdlen
  %mdsane = and i1 %mdnonzero, %mdwithin
  br i1 %mdsane, label %mdtail, label %ndrestore
mdtail:
  %mdnext = add i64 %mdpos, %mdcount
  %mdall = icmp eq i64 %mdnext, %mdend
  br i1 %mdall, label %mdaccept, label %mdboundary
mdboundary:
  %mdbp = getelementptr i8, ptr %mdbuf, i64 %mdnext
  %mdb = load i8, ptr %mdbp
  %mdsp = icmp eq i8 %mdb, 32
  %mdtab = icmp eq i8 %mdb, 9
  %mdcr = icmp eq i8 %mdb, 13
  %mdlf = icmp eq i8 %mdb, 10
  %mdw1 = or i1 %mdsp, %mdtab
  %mdw2 = or i1 %mdcr, %mdlf
  %mdws = or i1 %mdw1, %mdw2
  br i1 %mdws, label %mdaccept, label %ndrestore
mdaccept:
  %mdspans = load i1, ptr @j_parse_newline
  br i1 %mdspans, label %mdcountlines, label %mdcounted
mdcountlines:
  %dplines = load i64, ptr @j_input_docpar_lines
  %dpuse = icmp sge i64 %dplines, 0
  br i1 %dpuse, label %mdlinesdp, label %mdcountlinesdo
mdlinesdp:
  store i64 -1, ptr @j_input_docpar_lines
  br label %mdcounted
mdcountlinesdo:
  %mdcountedlines = call i64 @in_count_lines(ptr %mdslice, i64 %mdcount)
  br label %mdcounted
mdcounted:
  %mdlines = phi i64 [ 0, %mdaccept ], [ %dplines, %mdlinesdp ], [ %mdcountedlines, %mdcountlinesdo ]
  %mdhaslines = icmp ne i64 %mdlines, 0
  %mdlinep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %mdcolp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %mdline = load i64, ptr %mdlinep
  %mdnewline = add i64 %mdline, %mdlines
  store i64 %mdnewline, ptr %mdlinep
  br i1 %mdhaslines, label %mdtailcol, label %mdplaincol
mdtailcol:
  %mdtailv = call i64 @in_tail_column(ptr %mdslice, i64 %mdcount)
  store i64 %mdtailv, ptr %mdcolp
  br label %mdfinish
mdplaincol:
  %mdcol = load i64, ptr %mdcolp
  %mdplain = add i64 %mdcol, %mdcount
  store i64 %mdplain, ptr %mdcolp
  br label %mdfinish
mdfinish:
  store i64 %mdnext, ptr %mdposp
  br label %nddone
ndline:
  %ndposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %ndendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %ndbufp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %ndposv = load i64, ptr %ndposp
  %ndendv = load i64, ptr %ndendp
  %ndbufv = load ptr, ptr %ndbufp
  br label %ndscan
ndscan:
  %ndi = phi i64 [ %ndposv, %ndline ], [ %ndin, %ndstep ]
  %ndhave = icmp ult i64 %ndi, %ndendv
  br i1 %ndhave, label %ndbyte, label %nddecide
ndbyte:
  %ndq = getelementptr i8, ptr %ndbufv, i64 %ndi
  %ndb = load i8, ptr %ndq
  %ndisnl = icmp eq i8 %ndb, 10
  br i1 %ndisnl, label %ndfound, label %ndstep
ndstep:
  %ndin = add i64 %ndi, 1
  br label %ndscan
ndfound:
  %ndlinelen = sub i64 %ndi, %ndposv
  %ndlne0 = load ptr, ptr @j_error
  store ptr %ndlne0, ptr %ndole
  %ndlm0 = load ptr, ptr @j_parse_error_message
  store ptr %ndlm0, ptr %ndolm
  %ndlo0 = load i64, ptr @j_parse_error_offset
  store i64 %ndlo0, ptr %ndolo
  %ndlef0 = load i1, ptr @j_parse_error_eof
  store i1 %ndlef0, ptr %ndolef
  %ndlep0 = load ptr, ptr @j_parse_error_path
  store ptr %ndlep0, ptr %ndolep
  %ndslice = getelementptr i8, ptr %ndbufv, i64 %ndposv
  store i64 0, ptr %ndoff
  %ndval = call ptr @j_parse(ptr %ndslice, i64 %ndlinelen, ptr %ndoff)
  %ndok = icmp ne ptr %ndval, null
  br i1 %ndok, label %ndcheckused, label %ndrestore
ndcheckused:
  %ndused = load i64, ptr %ndoff
  %ndnonzero = icmp ugt i64 %ndused, 0
  %ndwithin = icmp ule i64 %ndused, %ndlinelen
  %ndusedok = and i1 %ndnonzero, %ndwithin
  br i1 %ndusedok, label %ndtail, label %ndrestore
ndtail:
  %ndwhole = icmp eq i64 %ndused, %ndlinelen
  br i1 %ndwhole, label %ndall, label %ndpart
ndpart:
  %ndnextidx = add i64 %ndposv, %ndused
  %ndq2 = getelementptr i8, ptr %ndbufv, i64 %ndnextidx
  %ndb2 = load i8, ptr %ndq2
  %ndsp2 = icmp eq i8 %ndb2, 32
  %ndtab2 = icmp eq i8 %ndb2, 9
  %ndcr2 = icmp eq i8 %ndb2, 13
  %ndwsa2 = or i1 %ndsp2, %ndtab2
  %ndws2 = or i1 %ndwsa2, %ndcr2
  br i1 %ndws2, label %ndthrough, label %ndrestore
ndthrough:
  store i64 %ndnextidx, ptr %ndposp
  %ndcolp2 = getelementptr %Input, ptr %reader, i32 0, i32 9
  %ndcolv2 = load i64, ptr %ndcolp2
  %ndcoln2 = add i64 %ndcolv2, %ndused
  store i64 %ndcoln2, ptr %ndcolp2
  br label %nddone
ndall:
  %ndafternl = add i64 %ndi, 1
  store i64 %ndafternl, ptr %ndposp
  %ndlinep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %ndlinev = load i64, ptr %ndlinep
  %ndlineno = add i64 %ndlinev, 1
  store i64 %ndlineno, ptr %ndlinep
  %ndcolp3 = getelementptr %Input, ptr %reader, i32 0, i32 9
  store i64 0, ptr %ndcolp3
  br label %nddone
nddone:
  %ndresult = phi ptr [ %ndval, %ndthrough ], [ %ndval, %ndall ], [ %mdval, %mdfinish ], [ @j_input_chunk, %mctake ]
  br label %returned
ndrestore:
  %ndle1 = load ptr, ptr %ndole
  store ptr %ndle1, ptr @j_error
  %ndlm1 = load ptr, ptr %ndolm
  store ptr %ndlm1, ptr @j_parse_error_message
  %ndlo1 = load i64, ptr %ndolo
  store i64 %ndlo1, ptr @j_parse_error_offset
  %ndlef1 = load i1, ptr %ndolef
  store i1 %ndlef1, ptr @j_parse_error_eof
  %ndlep1 = load ptr, ptr %ndolep
  store ptr %ndlep1, ptr @j_parse_error_path
  %ndworker = call i1 @j_pipeline_is_worker()
  br i1 %ndworker, label %ndgiveup, label %value
ndgiveup:
  call void @j_pipeline_worker_fail()
  %ndgposp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %ndgendp = getelementptr %Input, ptr %reader, i32 0, i32 7
  %ndgend = load i64, ptr %ndgendp
  store i64 %ndgend, ptr %ndgposp
  br label %loop
state:
  %fi = sub i64 %depth, 1
  %frame = call ptr @in_frame(ptr %reader, i64 %fi)
  %kind = load i32, ptr %frame
  %statep = getelementptr %InputFrame, ptr %frame, i32 0, i32 1
  %statevalue = load i32, ptr %statep
  switch i32 %statevalue, label %value [ i32 0, label %arrayfirst i32 1, label %separator i32 2, label %arraynext i32 3, label %objectfirst i32 4, label %colon i32 6, label %separator i32 7, label %objectnext ]
arrayfirst:
  %emptyarray = icmp eq i32 %c, 93
  br i1 %emptyarray, label %containerclose, label %value
arraynext:
  %badarrayclose = icmp eq i32 %c, 93
  br i1 %badarrayclose, label %arrayelementerror, label %value
arrayelementerror:
  call void @in_take(ptr %reader, i32 %c)
  call void @in_error_here(ptr %reader, ptr @in_array_element, i1 false)
  br label %problem
objectfirst:
  %emptyobject = icmp eq i32 %c, 125
  br i1 %emptyobject, label %containerclose, label %objectkey
objectnext:
  %badobjectclose = icmp eq i32 %c, 125
  br i1 %badobjectclose, label %objectpairerror, label %objectkey
objectpairerror:
  call void @in_take(ptr %reader, i32 %c)
  call void @in_error_here(ptr %reader, ptr @in_object_pair, i1 false)
  br label %problem
objectkey:
  %keyobject = icmp eq i32 %c, 123
  %keyarray = icmp eq i32 %c, 91
  %keycontainer = or i1 %keyobject, %keyarray
  br i1 %keycontainer, label %containerkeyerror, label %parsekey
containerkeyerror:
  br i1 %stream, label %streamkeyerror, label %value
streamkeyerror:
  %firstkey = icmp eq i32 %statevalue, 3
  %arrayreason = select i1 %firstkey, ptr @in_object_array, ptr @in_comma_array
  %objectreason = select i1 %firstkey, ptr @in_object_object, ptr @in_comma_object
  %streamreason = select i1 %keyarray, ptr %arrayreason, ptr %objectreason
  %keyreason = select i1 %stream, ptr %streamreason, ptr @in_keys
  call void @in_take(ptr %reader, i32 %c)
  call void @in_error_here(ptr %reader, ptr %keyreason, i1 false)
  br label %problem
parsekey:
  %key = call ptr @in_token(ptr %reader)
  %keyfailed = icmp eq ptr %key, null
  br i1 %keyfailed, label %problem, label %keytype
keytype:
  br label %storekey
keyerror:
  call void @in_error_here(ptr %reader, ptr @in_keys, i1 false)
  br label %problem
storekey:
  %keyp = getelementptr %InputFrame, ptr %frame, i32 0, i32 3
  store ptr %key, ptr %keyp
  store i32 4, ptr %statep
  br label %loop
colon:
  %iscolon = icmp eq i32 %c, 58
  br i1 %iscolon, label %colonkeycheck, label %colonother
colonkeycheck:
  call void @in_take(ptr %reader, i32 %c)
  %colonkeyp = getelementptr %InputFrame, ptr %frame, i32 0, i32 3
  %colonkey = load ptr, ptr %colonkeyp
  %colonkeytag = load i32, ptr %colonkey
  %validcolonkey = icmp eq i32 %colonkeytag, 4
  br i1 %validcolonkey, label %colonvalue, label %keyerror
colonother:
  %coloncomma = icmp eq i32 %c, 44
  %colonclose = icmp eq i32 %c, 125
  %colonstructural = or i1 %coloncomma, %colonclose
  br i1 %colonstructural, label %colonconsume, label %separatorerror
colonconsume:
  call void @in_take(ptr %reader, i32 %c)
  br label %colonerror
colonvalue:
  store i32 5, ptr %statep
  br label %loop
colonerror:
  call void @in_error_here(ptr %reader, ptr @in_parts, i1 false)
  br label %problem
separator:
  %arraykind = icmp eq i32 %kind, 5
  %closechar = select i1 %arraykind, i32 93, i32 125
  %isclose = icmp eq i32 %c, %closechar
  br i1 %isclose, label %containerclose, label %commacheck
commacheck:
  %comma = icmp eq i32 %c, 44
  br i1 %comma, label %commaadvance, label %separatorerror
commaadvance:
  call void @in_take(ptr %reader, i32 %c)
  %nextstate = select i1 %arraykind, i32 2, i32 7
  store i32 %nextstate, ptr %statep
  br label %loop
separatorerror:
  %boundary = call i1 @in_boundary(i32 %c)
  %separatorquote = icmp eq i32 %c, 34
  %nonquote = xor i1 %separatorquote, true
  %structuralboundary = and i1 %boundary, %nonquote
  br i1 %structuralboundary, label %separatordelimiter, label %separatortoken
separatortoken:
  %extra = call ptr @in_token(ptr %reader)
  %invalidtoken = icmp eq ptr %extra, null
  br i1 %invalidtoken, label %problem, label %separatorextra
separatorextra:
  br i1 %separatorquote, label %separatorreport, label %separatorend
separatorend:
  %separatorchar = call i32 @in_peek(ptr %reader)
  %separatorhaschar = icmp sge i32 %separatorchar, 0
  br i1 %separatorhaschar, label %separatortake, label %separatorreport
separatortake:
  call void @in_take(ptr %reader, i32 %separatorchar)
  br label %separatorreport
separatordelimiter:
  call void @in_take(ptr %reader, i32 %c)
  %extracolon = icmp eq i32 %c, 58
  br i1 %extracolon, label %outsidecolon, label %separatorreport
outsidecolon:
  call void @in_error_here(ptr %reader, ptr @in_colonoutside, i1 false)
  br label %problem
  br label %separatorreport
separatorreport:
  call void @in_error_here(ptr %reader, ptr @in_separator, i1 false)
  br label %problem
containerclose:
  call void @in_take(ptr %reader, i32 %c)
  %countp = getelementptr %InputFrame, ptr %frame, i32 0, i32 2
  %count = load i64, ptr %countp
  %empty = icmp eq i64 %count, 0
  %vp = getelementptr %InputFrame, ptr %frame, i32 0, i32 4
  %container = load ptr, ptr %vp
  %nonempty = xor i1 %empty, true
  %closingevent = and i1 %stream, %nonempty
  br i1 %closingevent, label %streamclose, label %popcontainer
streamclose:
  %lastpath = call ptr @in_path(ptr %reader)
  store i64 %fi, ptr %depthp
  call void @in_commit(ptr %reader, ptr null)
  %ending = call ptr @j_array()
  call void @j_push(ptr %ending, ptr %lastpath)
  br label %returned
popcontainer:
  store i64 %fi, ptr %depthp
  br i1 %stream, label %emptyvalue, label %containerready
emptyvalue:
  %closedarray = icmp eq i32 %kind, 5
  br i1 %closedarray, label %emptyarrayvalue, label %emptyobjectvalue
emptyarrayvalue:
  %emptyav = call ptr @j_array()
  br label %containerready
emptyobjectvalue:
  %emptyov = call ptr @j_object()
  br label %containerready
containerready:
  %closedvalue = phi ptr [ %container, %popcontainer ], [ %emptyav, %emptyarrayvalue ], [ %emptyov, %emptyobjectvalue ]
  br label %accept
value:
  switch i32 %c, label %scalar [ i32 91, label %openarray i32 123, label %openobject i32 93, label %unmatchedarray i32 125, label %unmatchedobject i32 44, label %unexpected i32 58, label %unexpected ]
openarray:
  br label %opencontainer
openobject:
  br label %opencontainer
opencontainer:
  %newkind = phi i32 [ 5, %openarray ], [ 6, %openobject ]
  %toodeep = icmp uge i64 %depth, 10000
  br i1 %toodeep, label %deptherror, label %pushcontainer
pushcontainer:
  call void @in_take(ptr %reader, i32 %c)
  call void @in_push_frame(ptr %reader, i32 %newkind)
  br label %loop
deptherror:
  call void @in_error_here(ptr %reader, ptr @in_depth, i1 false)
  br label %problem
unmatchedarray:
  %atop0 = icmp eq i64 %depth, 0
  %atop = and i1 %stream, %atop0
  %areason = select i1 %atop, ptr @in_top_array, ptr @in_unmatched_array
  call void @in_take(ptr %reader, i32 %c)
  call void @in_error_here(ptr %reader, ptr %areason, i1 false)
  br label %problem
unmatchedobject:
  %otop0 = icmp eq i64 %depth, 0
  %otop = and i1 %stream, %otop0
  %oreason = select i1 %otop, ptr @in_top_object, ptr @in_unmatched_object
  call void @in_take(ptr %reader, i32 %c)
  call void @in_error_here(ptr %reader, ptr %oreason, i1 false)
  br label %problem
unexpected:
  call void @in_take(ptr %reader, i32 %c)
  %unexpectedcolon = icmp eq i32 %c, 58
  %unexpectedreason = select i1 %unexpectedcolon, ptr @in_nokey, ptr @in_novalue
  call void @in_error_here(ptr %reader, ptr %unexpectedreason, i1 false)
  br label %problem
scalar:
  %atom = call ptr @in_token(ptr %reader)
  %atomfailed = icmp eq ptr %atom, null
  br i1 %atomfailed, label %problem, label %scalarstream
scalarstream:
  %inscalarcontainer = icmp ne i64 %depth, 0
  %scalarpending = and i1 %stream, %inscalarcontainer
  br i1 %scalarpending, label %scalarfinish, label %scalarready
scalarfinish:
  %scalarcomplete = call i1 @in_stream_finish(ptr %reader)
  br i1 %scalarcomplete, label %scalarready, label %problem
scalarready:
  br label %accept
accept:
  %accepted = phi ptr [ %closedvalue, %containerready ], [ %atom, %scalarready ]
  br i1 %stream, label %streampair, label %commitvalue
streampair:
  %path = call ptr @in_path(ptr %reader)
  %pair = call ptr @j_array()
  call void @j_push(ptr %pair, ptr %path)
  call void @j_push(ptr %pair, ptr %accepted)
  call void @in_commit(ptr %reader, ptr %accepted)
  br label %returned
commitvalue:
  call void @in_commit(ptr %reader, ptr %accepted)
  %afterdepth = load i64, ptr %depthp
  %completedroot = icmp eq i64 %afterdepth, 0
  br i1 %completedroot, label %returned, label %loop
returned:
  %result = phi ptr [ %ending, %streamclose ], [ %pair, %streampair ], [ %accepted, %commitvalue ], [ %ndresult, %nddone ]
  %lineno = getelementptr %Input, ptr %reader, i32 0, i32 8
  %line = call i64 @in_position_line(ptr %reader)
  %lastp = getelementptr %Input, ptr %reader, i32 0, i32 10
  store i64 %line, ptr %lastp
  ret ptr %result
problem:
  %problemstatus = call i32 @j_input_status(ptr %reader)
  %problemio = icmp eq i32 %problemstatus, 2
  br i1 %problemio, label %ioerror, label %problemkind
problemkind:
  br i1 %sequence, label %recover, label %ordinaryerror
recover:
  %recoverfailed = call i1 @in_seq_recover(ptr %reader)
  br i1 %recoverfailed, label %finish, label %loop
ordinaryerror:
  %errorvalue = load ptr, ptr @j_error
  %errorpath = load ptr, ptr @j_parse_error_path
  call void @in_discard_chunk(ptr %reader)
  store i64 0, ptr %depthp
  %streamerrors = call i1 @in_flag(ptr %reader, i32 16384)
  br i1 %streamerrors, label %errorevent, label %finish
errorevent:
  %errorpair = call ptr @j_array()
  call void @j_push(ptr %errorpair, ptr %errorvalue)
  call void @j_push(ptr %errorpair, ptr %errorpath)
  store ptr null, ptr @j_error
  %clearstatus = getelementptr %Input, ptr %reader, i32 0, i32 11
  store i32 0, ptr %clearstatus
  ret ptr %errorpair
ioerror:
  call void @j_input_close(ptr %reader)
  store i64 0, ptr %depthp
  br label %finish
finish:
  ret ptr null
}

; Counts line feeds sixteen bytes at a time; lane counters are folded every
; 255 blocks so the byte lanes cannot wrap.
define internal i64 @in_count_lines(ptr %data, i64 %length) {
entry:
  br label %outer
outer:
  %oi = phi i64 [ 0, %entry ], [ %ii, %fold ]
  %ocount = phi i64 [ 0, %entry ], [ %folded, %fold ]
  %oroom = add i64 %oi, 16
  %ofits = icmp ule i64 %oroom, %length
  br i1 %ofits, label %inner, label %loop
inner:
  %ii = phi i64 [ %oi, %outer ], [ %inext, %innernext ]
  %iblocks = phi i32 [ 0, %outer ], [ %iblocksnext, %innernext ]
  %iacc = phi <16 x i8> [ zeroinitializer, %outer ], [ %iaccnext, %innernext ]
  %ilimit = add i64 %ii, 16
  %ifits = icmp ule i64 %ilimit, %length
  %iroom = icmp ult i32 %iblocks, 255
  %igo = and i1 %ifits, %iroom
  br i1 %igo, label %innerbody, label %fold
innerbody:
  %quad = add i64 %ii, 64
  %quadfits = icmp ule i64 %quad, %length
  %quadroom = icmp ult i32 %iblocks, 252
  %quadgo = and i1 %quadfits, %quadroom
  br i1 %quadgo, label %quadbody, label %singlebody
quadbody:
  %qp0 = getelementptr i8, ptr %data, i64 %ii
  %qp1 = getelementptr i8, ptr %qp0, i64 16
  %qp2 = getelementptr i8, ptr %qp0, i64 32
  %qp3 = getelementptr i8, ptr %qp0, i64 48
  %q0 = load <16 x i8>, ptr %qp0, align 1
  %q1 = load <16 x i8>, ptr %qp1, align 1
  %q2 = load <16 x i8>, ptr %qp2, align 1
  %q3 = load <16 x i8>, ptr %qp3, align 1
  %e0 = icmp eq <16 x i8> %q0, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %e1 = icmp eq <16 x i8> %q1, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %e2 = icmp eq <16 x i8> %q2, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %e3 = icmp eq <16 x i8> %q3, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %z0 = zext <16 x i1> %e0 to <16 x i8>
  %z1 = zext <16 x i1> %e1 to <16 x i8>
  %z2 = zext <16 x i1> %e2 to <16 x i8>
  %z3 = zext <16 x i1> %e3 to <16 x i8>
  %s01 = add <16 x i8> %z0, %z1
  %s23 = add <16 x i8> %z2, %z3
  %s0123 = add <16 x i8> %s01, %s23
  %qacc = add <16 x i8> %iacc, %s0123
  %qblocks = add i32 %iblocks, 4
  br label %innernext
singlebody:
  %vp = getelementptr i8, ptr %data, i64 %ii
  %v = load <16 x i8>, ptr %vp, align 1
  %vlf = icmp eq <16 x i8> %v, <i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10, i8 10>
  %vone = zext <16 x i1> %vlf to <16 x i8>
  %sacc = add <16 x i8> %iacc, %vone
  %sblocks = add i32 %iblocks, 1
  br label %innernext
innernext:
  %iaccnext = phi <16 x i8> [ %qacc, %quadbody ], [ %sacc, %singlebody ]
  %iblocksnext = phi i32 [ %qblocks, %quadbody ], [ %sblocks, %singlebody ]
  %step = phi i64 [ 64, %quadbody ], [ 16, %singlebody ]
  %inext = add i64 %ii, %step
  br label %inner
fold:
  %wide = zext <16 x i8> %iacc to <16 x i64>
  %part = call i64 @llvm.vector.reduce.add.v16i64(<16 x i64> %wide)
  %folded = add i64 %ocount, %part
  br label %outer
loop:
  %i = phi i64 [ %oi, %outer ], [ %next, %body ]
  %count = phi i64 [ %ocount, %outer ], [ %sum, %body ]
  %done = icmp uge i64 %i, %length
  br i1 %done, label %exit, label %body
body:
  %p = getelementptr i8, ptr %data, i64 %i
  %c = load i8, ptr %p
  %lf = icmp eq i8 %c, 10
  %one = zext i1 %lf to i64
  %sum = add i64 %count, %one
  %next = add i64 %i, 1
  br label %loop
exit:
  ret i64 %count
}

declare i64 @llvm.vector.reduce.add.v16i64(<16 x i64>)

; Column after the last line feed in a span known to contain one.
define internal i64 @in_tail_column(ptr %data, i64 %length) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %length, %entry ], [ %prev, %body ]
  %prev = sub i64 %i, 1
  %p = getelementptr i8, ptr %data, i64 %prev
  %c = load i8, ptr %p
  %lf = icmp eq i8 %c, 10
  br i1 %lf, label %found, label %body
body:
  %empty = icmp eq i64 %prev, 0
  br i1 %empty, label %found, label %loop
found:
  %column = sub i64 %length, %i
  ret i64 %column
}

define internal void @in_discard_chunk(ptr %reader) {
entry:
  %cp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %column = load i64, ptr %cp
  %part = urem i64 %column, 4091
  %remaining = sub i64 4091, %part
  %newline = icmp eq i64 %column, 0
  br i1 %newline, label %done, label %loop
loop:
  %i = phi i64 [0, %entry], [%next, %consume]
  %room = icmp ult i64 %i, %remaining
  br i1 %room, label %peek, label %done
peek:
  %c = call i32 @in_peek(ptr %reader)
  %end = icmp slt i32 %c, 0
  br i1 %end, label %done, label %consume
consume:
  call void @in_take(ptr %reader, i32 %c)
  %lf = icmp eq i32 %c, 10
  %next = add i64 %i, 1
  br i1 %lf, label %done, label %loop
done:
  ret void
}

define internal i64 @in_position_line(ptr %reader) {
entry:
  %lp = getelementptr %Input, ptr %reader, i32 0, i32 8
  %line = load i64, ptr %lp
  %cp = getelementptr %Input, ptr %reader, i32 0, i32 9
  %column = load i64, ptr %cp
  %previous = sub i64 %line, 1
  %newline = icmp eq i64 %column, 0
  br i1 %newline, label %withoutnewline, label %scanstart
scanstart:
  %pp = getelementptr %Input, ptr %reader, i32 0, i32 6
  %ep = getelementptr %Input, ptr %reader, i32 0, i32 7
  %bp = getelementptr %Input, ptr %reader, i32 0, i32 5
  %position = load i64, ptr %pp
  %end = load i64, ptr %ep
  %buffer = load ptr, ptr %bp
  %chunkcolumn = urem i64 %column, 4091
  %remaining = sub i64 4091, %chunkcolumn
  %limit = add i64 %position, %remaining
  br label %scan
scan:
  %i = phi i64 [%position, %scanstart], [%next, %byte]
  %available = icmp ult i64 %i, %end
  %inchunk = icmp ult i64 %i, %limit
  %more = and i1 %available, %inchunk
  br i1 %more, label %byte, label %withoutnewline
byte:
  %p = getelementptr i8, ptr %buffer, i64 %i
  %c = load i8, ptr %p
  %lf = icmp eq i8 %c, 10
  %next = add i64 %i, 1
  br i1 %lf, label %withnewline, label %scan
withnewline:
  ret i64 %line
withoutnewline:
  ret i64 %previous
}

define internal ptr @in_utf8(ptr %value) {
entry:
  %data = call ptr @in_data(ptr %value)
  %length = call i64 @in_len(ptr %value)
  %out = call ptr @j_buffer_new()
  %offset = alloca i64
  %encoded = alloca [4 x i8]
  store i64 0, ptr %offset
  br label %loop
loop:
  %position = load i64, ptr %offset
  %more = icmp ult i64 %position, %length
  br i1 %more, label %character, label %done
character:
  %codepoint = call i32 @j_utf8_next(ptr %data, i64 %length, ptr %offset)
  %size = call i64 @j_utf8_put(ptr %encoded, i32 %codepoint)
  call void @j_buffer_append(ptr %out, ptr %encoded, i64 %size)
  br label %loop
done:
  %result = call ptr @j_buffer_value(ptr %out)
  ret ptr %result
}

define internal ptr @in_raw_line(ptr %reader) {
entry:
  br label %file
file:
  %active = call i1 @in_open(ptr %reader)
  br i1 %active, label %begin, label %finish
begin:
  %b = call ptr @j_buffer_new()
  %linep = getelementptr %Input, ptr %reader, i32 0, i32 8
  %line = load i64, ptr %linep
  br label %loop
loop:
  %used = phi i64 [ 0, %begin ], [ %next, %byte ]
  %c = call i32 @in_peek(ptr %reader)
  %eof = icmp eq i32 %c, -1
  br i1 %eof, label %endfile, label %check
check:
  %io = icmp eq i32 %c, -2
  br i1 %io, label %error, label %character
character:
  call void @in_take(ptr %reader, i32 %c)
  %lf = icmp eq i32 %c, 10
  br i1 %lf, label %value, label %byte
byte:
  %small = trunc i32 %c to i8
  call void @j_buffer_byte(ptr %b, i8 %small)
  %next = add i64 %used, 1
  br label %loop
endfile:
  call void @j_input_close(ptr %reader)
  %status = call i32 @j_input_status(ptr %reader)
  %bad = icmp ne i32 %status, 0
  br i1 %bad, label %finish, label %tailcheck
tailcheck:
  %tail = icmp ne i64 %used, 0
  br i1 %tail, label %value, label %file
value:
  %linevalue = call ptr @j_buffer_value(ptr %b)
  %lastp = getelementptr %Input, ptr %reader, i32 0, i32 10
  store i64 %line, ptr %lastp
  %validline = call ptr @in_utf8(ptr %linevalue)
  ret ptr %validline
error:
  call void @j_input_close(ptr %reader)
  br label %finish
finish:
  ret ptr null
}

define internal ptr @in_one(ptr %reader) {
entry:
  %raw = call i1 @in_flag(ptr %reader, i32 1)
  br i1 %raw, label %line, label %json
line:
  %r = call ptr @in_raw_line(ptr %reader)
  ret ptr %r
json:
  %j = call ptr @in_json(ptr %reader)
  ret ptr %j
}

define ptr @j_input_next(ptr %reader) {
entry:
  %statusp = getelementptr %Input, ptr %reader, i32 0, i32 11
  store i32 0, ptr %statusp
  %slurp = call i1 @in_flag(ptr %reader, i32 4)
  br i1 %slurp, label %slurpcheck, label %one
one:
  %value = call ptr @in_one(ptr %reader)
  ret ptr %value
slurpcheck:
  %slurpedp = getelementptr %Input, ptr %reader, i32 0, i32 15
  %slurped = load i1, ptr %slurpedp
  br i1 %slurped, label %finish, label %slurpbegin
slurpbegin:
  %accp = getelementptr %Input, ptr %reader, i32 0, i32 24
  %oldacc = load ptr, ptr %accp
  %haveacc = icmp ne ptr %oldacc, null
  %raw = call i1 @in_flag(ptr %reader, i32 1)
  br i1 %raw, label %rawbegin, label %jsonbegin
jsonbegin:
  br i1 %haveacc, label %jsonresume, label %jsonnew
jsonnew:
  %newall = call ptr @j_array()
  store ptr %newall, ptr %accp
  br label %jsonresume
jsonresume:
  %all = phi ptr [ %oldacc, %jsonbegin ], [ %newall, %jsonnew ]
  br label %jsonloop
jsonloop:
  %item = call ptr @in_one(ptr %reader)
  %end = icmp eq ptr %item, null
  br i1 %end, label %jsondone, label %jsonappend
jsonappend:
  call void @j_push(ptr %all, ptr %item)
  br label %jsonloop
jsondone:
  %jsonstatus = load i32, ptr %statusp
  %jsonbad = icmp ne i32 %jsonstatus, 0
  br i1 %jsonbad, label %finish, label %jsonresult
jsonresult:
  store i1 true, ptr %slurpedp
  store ptr null, ptr %accp
  ret ptr %all
rawbegin:
  br i1 %haveacc, label %rawresume, label %rawnew
rawnew:
  %newb = call ptr @j_buffer_new()
  store ptr %newb, ptr %accp
  br label %rawresume
rawresume:
  %b = phi ptr [ %oldacc, %rawbegin ], [ %newb, %rawnew ]
  br label %rawfile
rawfile:
  %active = call i1 @in_open(ptr %reader)
  br i1 %active, label %rawloop, label %rawdone
rawloop:
  %c = call i32 @in_peek(ptr %reader)
  %raweof = icmp eq i32 %c, -1
  br i1 %raweof, label %rawclose, label %rawcheck
rawcheck:
  %rawio = icmp eq i32 %c, -2
  br i1 %rawio, label %rawerror, label %rawbyte
rawbyte:
  call void @in_take(ptr %reader, i32 %c)
  %byte = trunc i32 %c to i8
  call void @j_buffer_byte(ptr %b, i8 %byte)
  br label %rawloop
rawclose:
  call void @j_input_close(ptr %reader)
  %closestatus = load i32, ptr %statusp
  %closebad = icmp ne i32 %closestatus, 0
  br i1 %closebad, label %finish, label %rawfile
rawdone:
  %rawstatus = load i32, ptr %statusp
  %rawbad = icmp ne i32 %rawstatus, 0
  br i1 %rawbad, label %finish, label %rawresult
rawresult:
  store i1 true, ptr %slurpedp
  store ptr null, ptr %accp
  %rawvalue = call ptr @j_buffer_value(ptr %b)
  %lp = getelementptr %Input, ptr %reader, i32 0, i32 8
  %parserline = load i64, ptr %lp
  %lastline = sub i64 %parserline, 1
  %lastp = getelementptr %Input, ptr %reader, i32 0, i32 10
  store i64 %lastline, ptr %lastp
  %validraw = call ptr @in_utf8(ptr %rawvalue)
  ret ptr %validraw
rawerror:
  call void @j_input_close(ptr %reader)
  br label %finish
finish:
  ret ptr null
}

; The cursor, byte buffer and frame storage are permanent. Only JSON edges move.
define void @j_input_trace(ptr %reader) {
entry:
  %files = load ptr, ptr %reader
  %newfiles = call ptr @j_gc_value(ptr %files)
  store ptr %newfiles, ptr %reader
  %namep = getelementptr %Input, ptr %reader, i32 0, i32 4
  %name = load ptr, ptr %namep
  %newname = call ptr @j_gc_value(ptr %name)
  store ptr %newname, ptr %namep
  %depthp = getelementptr %Input, ptr %reader, i32 0, i32 21
  %depth = load i64, ptr %depthp
  %accp = getelementptr %Input, ptr %reader, i32 0, i32 24
  %acc = load ptr, ptr %accp
  %hasacc = icmp ne ptr %acc, null
  br i1 %hasacc, label %accumulator, label %frames
accumulator:
  %raw = call i1 @in_flag(ptr %reader, i32 1)
  br i1 %raw, label %rawbuffer, label %jsonacc
jsonacc:
  %newacc = call ptr @j_gc_value(ptr %acc)
  store ptr %newacc, ptr %accp
  br label %frames
rawbuffer:
  %isnew = alloca i1
  %newbuffer = call ptr @j_gc_copy(ptr %acc, i64 24, ptr %isnew)
  store ptr %newbuffer, ptr %accp
  %fresh = load i1, ptr %isnew
  br i1 %fresh, label %rawdata, label %frames
rawdata:
  %bytes = load ptr, ptr %newbuffer
  %capacityp = getelementptr %InputBuffer, ptr %newbuffer, i32 0, i32 2
  %capacity = load i64, ptr %capacityp
  %newbytes = call ptr @j_gc_copy(ptr %bytes, i64 %capacity, ptr %isnew)
  store ptr %newbytes, ptr %newbuffer
  br label %frames
frames:
  br label %loop
loop:
  %i = phi i64 [ 0, %frames ], [ %next, %frame ]
  %done = icmp uge i64 %i, %depth
  br i1 %done, label %finish, label %frame
frame:
  %f = call ptr @in_frame(ptr %reader, i64 %i)
  %kp = getelementptr %InputFrame, ptr %f, i32 0, i32 3
  %key = load ptr, ptr %kp
  %newkey = call ptr @j_gc_value(ptr %key)
  store ptr %newkey, ptr %kp
  %vp = getelementptr %InputFrame, ptr %f, i32 0, i32 4
  %value = load ptr, ptr %vp
  %newvalue = call ptr @j_gc_value(ptr %value)
  store ptr %newvalue, ptr %vp
  %next = add i64 %i, 1
  br label %loop
finish:
  ret void
}
