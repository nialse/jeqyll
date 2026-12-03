; Input projection: which parts of each input value a program can observe.
;
; The analysis walks the compiled AST from the output backwards. A demand is
; NONE (false: the input is never observed), TOP (true: the whole value may be
; observed), a map (object) from member names to member demands, meaning the
; value is only ever indexed by those names, SHALLOW (the number 0: only the
; value's shape is observed, as by length), or EACH (a one-element array
; holding the demand on every element of an array). Anything the analysis does not
; model demands TOP, so an unknown construct can only make projection weaker.
; Programs that read further inputs, define functions or load modules are not
; projected at all, nor are raw, slurped, sequence or streamed inputs.
;
; The result is frozen into permanent storage as a %PD tree for the parser:
; { i32 kind (0 none, 1 top, 2 members, 3 shallow, 4 each), i32 count,
;   ptr entries (for each: the element plan), i64 mask },
; each entry { ptr name bytes, i64 name length, ptr child %PD, ptr name as a
; permanent string value shared by every projected object }; bit n of the
; mask is set when some member name has a length congruent to n modulo 64.

%V = type { i32, i32, double, i64, i64, ptr, ptr }
%N = type { i32, i32, ptr, ptr, ptr, ptr, ptr, i64, i64 }
%PD = type { i32, i32, ptr, i64 }
%PE = type { ptr, i64, ptr, ptr }

@pj_word_input = private constant [6 x i8] c"input\00"
@pj_word_inputs = private constant [7 x i8] c"inputs\00"
@pj_word_def = private constant [4 x i8] c"def\00"
@pj_word_import = private constant [7 x i8] c"import\00"
@pj_word_include = private constant [8 x i8] c"include\00"
@pj_name_select = private constant [7 x i8] c"select\00"
@pj_name_empty = private constant [6 x i8] c"empty\00"
@pj_name_length = private constant [7 x i8] c"length\00"
@pj_name_map = private constant [4 x i8] c"map\00"
@pj_name_group_by = private constant [9 x i8] c"group_by\00"
@pj_name_sort_by = private constant [8 x i8] c"sort_by\00"
@pj_name_unique_by = private constant [10 x i8] c"unique_by\00"
@pj_name_min_by = private constant [7 x i8] c"min_by\00"
@pj_name_max_by = private constant [7 x i8] c"max_by\00"

declare ptr @j_bool(i1)
declare ptr @j_num(double)
declare ptr @j_array()
declare void @j_push(ptr, ptr)
declare ptr @j_at(ptr, i64)
declare ptr @j_object()
declare void @j_put(ptr, ptr, ptr)
declare ptr @j_get(ptr, ptr)
declare i1 @j_is(ptr, ptr)
declare ptr @j_alloc_permanent(i64)
declare void @j_copy(ptr, ptr, i64)

define internal ptr @pj_none() {
  %v = call ptr @j_bool(i1 false)
  ret ptr %v
}

define internal ptr @pj_top() {
  %v = call ptr @j_bool(i1 true)
  ret ptr %v
}

define internal ptr @pj_shallow() {
  %v = call ptr @j_num(double 0.0)
  ret ptr %v
}

define internal ptr @pj_each(ptr %element) {
  %a = call ptr @j_array()
  call void @j_push(ptr %a, ptr %element)
  ret ptr %a
}

; The demand on the elements of an array whose demand is %d.
define internal ptr @pj_elem(ptr %d) {
entry:
  %t = load i32, ptr %d
  switch i32 %t, label %top [ i32 0, label %none i32 1, label %none i32 3, label %none i32 5, label %each ]
none:
  %n = call ptr @pj_none()
  ret ptr %n
each:
  %e = call ptr @j_at(ptr %d, i64 0)
  ret ptr %e
top:
  %tp = call ptr @pj_top()
  ret ptr %tp
}

define internal i32 @pj_tag(ptr %v) {
  %t = load i32, ptr %v
  ret i32 %t
}

; Union of two demands. Maps are merged into a fresh object.
define internal ptr @pj_union(ptr %a, ptr %b) {
entry:
  %ta = call i32 @pj_tag(ptr %a)
  %tb = call i32 @pj_tag(ptr %b)
  %anone = icmp ule i32 %ta, 1
  br i1 %anone, label %retb, label %checkb
retb:
  ret ptr %b
checkb:
  %bnone = icmp ule i32 %tb, 1
  br i1 %bnone, label %reta, label %checktop
reta:
  ret ptr %a
checktop:
  %atop = icmp eq i32 %ta, 2
  %btop = icmp eq i32 %tb, 2
  %anytop = or i1 %atop, %btop
  br i1 %anytop, label %top, label %kinds
top:
  %t = call ptr @pj_top()
  ret ptr %t
kinds:
  %same = icmp eq i32 %ta, %tb
  br i1 %same, label %samekind, label %mixed
samekind:
  switch i32 %ta, label %top [ i32 6, label %merge i32 3, label %reta2 i32 5, label %eachmerge ]
reta2:
  ret ptr %a
eachmerge:
  %ea = call ptr @j_at(ptr %a, i64 0)
  %eb = call ptr @j_at(ptr %b, i64 0)
  %eu = call ptr @pj_union(ptr %ea, ptr %eb)
  %ee = call ptr @pj_each(ptr %eu)
  ret ptr %ee
mixed:
  %aeach = icmp eq i32 %ta, 5
  %beach = icmp eq i32 %tb, 5
  %ashallow = icmp eq i32 %ta, 3
  %bshallow = icmp eq i32 %tb, 3
  %aeb = and i1 %aeach, %bshallow
  %bea = and i1 %beach, %ashallow
  br i1 %aeb, label %reta2, label %mixed2
mixed2:
  br i1 %bea, label %retb2, label %top
retb2:
  ret ptr %b
merge:
  %out = call ptr @j_object()
  call void @pj_copy_members(ptr %out, ptr %a)
  %blp = getelementptr %V, ptr %b, i32 0, i32 3
  %bdp = getelementptr %V, ptr %b, i32 0, i32 5
  %bn = load i64, ptr %blp
  %bdata = load ptr, ptr %bdp
  br label %loop
loop:
  %i = phi i64 [ 0, %merge ], [ %next, %put ]
  %done = icmp eq i64 %i, %bn
  br i1 %done, label %finish, label %body
body:
  %ki = mul i64 %i, 2
  %kp = getelementptr ptr, ptr %bdata, i64 %ki
  %k = load ptr, ptr %kp
  %vp = getelementptr ptr, ptr %kp, i64 1
  %bv = load ptr, ptr %vp
  %av = call ptr @j_get(ptr %out, ptr %k)
  %merged = call ptr @pj_union(ptr %av, ptr %bv)
  br label %put
put:
  call void @j_put(ptr %out, ptr %k, ptr %merged)
  %next = add i64 %i, 1
  br label %loop
finish:
  ret ptr %out
}

define internal void @pj_copy_members(ptr %out, ptr %from) {
entry:
  %lp = getelementptr %V, ptr %from, i32 0, i32 3
  %dp = getelementptr %V, ptr %from, i32 0, i32 5
  %n = load i64, ptr %lp
  %data = load ptr, ptr %dp
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %finish, label %body
body:
  %ki = mul i64 %i, 2
  %kp = getelementptr ptr, ptr %data, i64 %ki
  %k = load ptr, ptr %kp
  %vp = getelementptr ptr, ptr %kp, i64 1
  %v = load ptr, ptr %vp
  call void @j_put(ptr %out, ptr %k, ptr %v)
  %next = add i64 %i, 1
  br label %loop
finish:
  ret void
}

; Child pointer field %index (2 = a, 3 = b, 4 = c) of an AST node.
define internal ptr @pj_child(ptr %node, i32 %index) {
  %wide = zext i32 %index to i64
  %slot = sub i64 %wide, 1
  %offset = shl i64 %slot, 3
  %p = getelementptr i8, ptr %node, i64 %offset
  %v = load ptr, ptr %p
  ret ptr %v
}

; Demand on a node's input, given the demand on its output. Every child is
; analysed even when the answer is already TOP.
define internal ptr @pj_demand(ptr %node, ptr %out) {
entry:
  %absent = icmp eq ptr %node, null
  br i1 %absent, label %none, label %dispatch
dispatch:
  %kind = load i32, ptr %node
  %a = call ptr @pj_child(ptr %node, i32 2)
  %b = call ptr @pj_child(ptr %node, i32 3)
  %c = call ptr @pj_child(ptr %node, i32 4)
  %top = call ptr @pj_top()
  switch i32 %kind, label %unknown [
    i32 0, label %none
    i32 1, label %identity
    i32 2, label %pipe
    i32 3, label %comma
    i32 4, label %binary
    i32 5, label %field
    i32 6, label %iterate
    i32 7, label %call
    i32 8, label %wholea
    i32 9, label %object
    i32 10, label %none
    i32 11, label %binding
    i32 13, label %conditional
    i32 14, label %try
    i32 15, label %wholea
    i32 16, label %optional
    i32 21, label %alternative
  ]
none:
  %n = call ptr @pj_none()
  ret ptr %n
identity:
  ret ptr %out
pipe:
  %rhs = call ptr @pj_demand(ptr %b, ptr %out)
  %lhs = call ptr @pj_demand(ptr %a, ptr %rhs)
  ret ptr %lhs
comma:
  %ca = call ptr @pj_demand(ptr %a, ptr %out)
  %cb = call ptr @pj_demand(ptr %b, ptr %out)
  %cu = call ptr @pj_union(ptr %ca, ptr %cb)
  ret ptr %cu
binary:
  %ba = call ptr @pj_demand(ptr %a, ptr %top)
  %bb = call ptr @pj_demand(ptr %b, ptr %top)
  %bu = call ptr @pj_union(ptr %ba, ptr %bb)
  ret ptr %bu
field:
  %keykind = load i32, ptr %b
  %literalkey = icmp eq i32 %keykind, 0
  br i1 %literalkey, label %fieldliteral, label %fieldgeneral
fieldliteral:
  %key = call ptr @pj_child(ptr %b, i32 2)
  %keytag = call i32 @pj_tag(ptr %key)
  %stringkey = icmp eq i32 %keytag, 4
  br i1 %stringkey, label %fieldmap, label %fieldnumber
fieldnumber:
  %numberkey = icmp eq i32 %keytag, 3
  br i1 %numberkey, label %fieldindex, label %fieldgeneral
fieldindex:
  %ixd = call ptr @pj_each(ptr %out)
  %fid = call ptr @pj_demand(ptr %a, ptr %ixd)
  ret ptr %fid
fieldmap:
  %map = call ptr @j_object()
  call void @j_put(ptr %map, ptr %key, ptr %out)
  %fd = call ptr @pj_demand(ptr %a, ptr %map)
  ret ptr %fd
fieldgeneral:
  %ga = call ptr @pj_demand(ptr %a, ptr %top)
  %gb = call ptr @pj_demand(ptr %b, ptr %top)
  %gu = call ptr @pj_union(ptr %ga, ptr %gb)
  ret ptr %gu
iterate:
  %itd = call ptr @pj_each(ptr %out)
  %iterd = call ptr @pj_demand(ptr %a, ptr %itd)
  ret ptr %iterd
wholea:
  %wa = call ptr @pj_demand(ptr %a, ptr %top)
  %wu = call ptr @pj_union(ptr %wa, ptr %top)
  ret ptr %wu
call:
  %argsd = call ptr @pj_args(ptr %b)
  %argslp = getelementptr %V, ptr %b, i32 0, i32 3
  %arity = load i64, ptr %argslp
  %isselect = call i1 @j_is(ptr %a, ptr @pj_name_select)
  %oneargs = icmp eq i64 %arity, 1
  %select = and i1 %isselect, %oneargs
  br i1 %select, label %selectcall, label %emptycheck
selectcall:
  %su = call ptr @pj_union(ptr %argsd, ptr %out)
  ret ptr %su
emptycheck:
  %isempty = call i1 @j_is(ptr %a, ptr @pj_name_empty)
  %noargs = icmp eq i64 %arity, 0
  %empty = and i1 %isempty, %noargs
  br i1 %empty, label %none, label %lengthcheck
lengthcheck:
  %islength = call i1 @j_is(ptr %a, ptr @pj_name_length)
  %length = and i1 %islength, %noargs
  br i1 %length, label %shallow, label %mapcheck
shallow:
  %sh = call ptr @pj_shallow()
  ret ptr %sh
mapcheck:
  %ismap = call i1 @j_is(ptr %a, ptr @pj_name_map)
  %map1 = and i1 %ismap, %oneargs
  br i1 %map1, label %mapcall, label %groupcheck
mapcall:
  %mapd = call ptr @pj_each(ptr %argsd)
  ret ptr %mapd
groupcheck:
  %isgroup = call i1 @j_is(ptr %a, ptr @pj_name_group_by)
  %group1 = and i1 %isgroup, %oneargs
  br i1 %group1, label %groupcall, label %sortcheck
groupcall:
  %gy1 = call ptr @pj_elem(ptr %out)
  %gy = call ptr @pj_elem(ptr %gy1)
  %gyu = call ptr @pj_union(ptr %gy, ptr %argsd)
  %ge = call ptr @pj_each(ptr %gyu)
  ret ptr %ge
sortcheck:
  %issort = call i1 @j_is(ptr %a, ptr @pj_name_sort_by)
  %isunique = call i1 @j_is(ptr %a, ptr @pj_name_unique_by)
  %sortlike = or i1 %issort, %isunique
  %sort1 = and i1 %sortlike, %oneargs
  br i1 %sort1, label %sortcall, label %extremecheck
sortcall:
  %sy = call ptr @pj_elem(ptr %out)
  %su2 = call ptr @pj_union(ptr %sy, ptr %argsd)
  %se = call ptr @pj_each(ptr %su2)
  ret ptr %se
extremecheck:
  %ismin = call i1 @j_is(ptr %a, ptr @pj_name_min_by)
  %ismax = call i1 @j_is(ptr %a, ptr @pj_name_max_by)
  %extreme = or i1 %ismin, %ismax
  %extreme1 = and i1 %extreme, %oneargs
  br i1 %extreme1, label %extremecall, label %builtin
extremecall:
  %xu = call ptr @pj_union(ptr %out, ptr %argsd)
  %xe = call ptr @pj_each(ptr %xu)
  ret ptr %xe
builtin:
  %bu2 = call ptr @pj_union(ptr %argsd, ptr %top)
  ret ptr %bu2
object:
  %od = call ptr @pj_pairs(ptr %a)
  ret ptr %od
binding:
  %patternkind = load i32, ptr %b
  %simple = icmp eq i32 %patternkind, 10
  %source = call ptr @pj_demand(ptr %a, ptr %top)
  br i1 %simple, label %bindbody, label %bindgeneral
bindbody:
  %body = call ptr @pj_demand(ptr %c, ptr %out)
  %bindu = call ptr @pj_union(ptr %source, ptr %body)
  ret ptr %bindu
bindgeneral:
  %gbody = call ptr @pj_demand(ptr %c, ptr %top)
  %gbu = call ptr @pj_union(ptr %gbody, ptr %top)
  ret ptr %gbu
conditional:
  %cond = call ptr @pj_demand(ptr %a, ptr %top)
  %then = call ptr @pj_demand(ptr %b, ptr %out)
  %else = call ptr @pj_demand(ptr %c, ptr %out)
  %cu1 = call ptr @pj_union(ptr %cond, ptr %then)
  %cu2 = call ptr @pj_union(ptr %cu1, ptr %else)
  ret ptr %cu2
try:
  %body2 = call ptr @pj_demand(ptr %a, ptr %out)
  %handler = call ptr @pj_demand(ptr %b, ptr %top)
  %tu = call ptr @pj_union(ptr %body2, ptr %handler)
  ret ptr %tu
optional:
  %od2 = call ptr @pj_demand(ptr %a, ptr %out)
  ret ptr %od2
alternative:
  %al = call ptr @pj_demand(ptr %a, ptr %out)
  %ar = call ptr @pj_demand(ptr %b, ptr %out)
  %au = call ptr @pj_union(ptr %al, ptr %ar)
  ret ptr %au
unknown:
  ret ptr %top
}

; Argument filters are evaluated against the call's input (or values derived
; from it); each is analysed as fully observed.
define internal ptr @pj_args(ptr %args) {
entry:
  %top = call ptr @pj_top()
  %none = call ptr @pj_none()
  %absent = icmp eq ptr %args, null
  br i1 %absent, label %empty, label %start
empty:
  ret ptr %none
start:
  %lp = getelementptr %V, ptr %args, i32 0, i32 3
  %dp = getelementptr %V, ptr %args, i32 0, i32 5
  %n = load i64, ptr %lp
  %data = load ptr, ptr %dp
  br label %loop
loop:
  %i = phi i64 [ 0, %start ], [ %next, %body ]
  %acc = phi ptr [ %none, %start ], [ %merged, %body ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %finish, label %body
body:
  %p = getelementptr ptr, ptr %data, i64 %i
  %arg = load ptr, ptr %p
  %d = call ptr @pj_demand(ptr %arg, ptr %top)
  %merged = call ptr @pj_union(ptr %acc, ptr %d)
  %next = add i64 %i, 1
  br label %loop
finish:
  ret ptr %acc
}

; Object construction: alternating key and value filters.
define internal ptr @pj_pairs(ptr %pairs) {
entry:
  %r = call ptr @pj_args(ptr %pairs)
  ret ptr %r
}

define internal i1 @pj_ident_byte(i8 %c) {
  %lower = or i8 %c, 32
  %la = sub i8 %lower, 97
  %letter = icmp ult i8 %la, 26
  %d = sub i8 %c, 48
  %digit = icmp ult i8 %d, 10
  %under = icmp eq i8 %c, 95
  %ld = or i1 %letter, %digit
  %r = or i1 %ld, %under
  ret i1 %r
}

; True when %word (NUL-terminated) occurs in the source as a whole identifier.
define internal i1 @pj_has_word(ptr %source, i64 %length, ptr %word) {
entry:
  br label %wlen
wlen:
  %wl = phi i64 [ 0, %entry ], [ %wlnext, %wlbody ]
  %wlp = getelementptr i8, ptr %word, i64 %wl
  %wlc = load i8, ptr %wlp
  %wlend = icmp eq i8 %wlc, 0
  %wlnext = add i64 %wl, 1
  br i1 %wlend, label %scanstart, label %wlbody
wlbody:
  br label %wlen
scanstart:
  br label %scan
scan:
  %i = phi i64 [ 0, %scanstart ], [ %inext, %advance ]
  %stop = add i64 %i, %wl
  %fits = icmp ule i64 %stop, %length
  br i1 %fits, label %compare, label %no
compare:
  br label %cmploop
cmploop:
  %j = phi i64 [ 0, %compare ], [ %jnext, %cmpnext ]
  %cmpdone = icmp eq i64 %j, %wl
  br i1 %cmpdone, label %edges, label %cmpbody
cmpbody:
  %si = add i64 %i, %j
  %sp = getelementptr i8, ptr %source, i64 %si
  %sc = load i8, ptr %sp
  %wp = getelementptr i8, ptr %word, i64 %j
  %wc = load i8, ptr %wp
  %same = icmp eq i8 %sc, %wc
  br i1 %same, label %cmpnext, label %advance
cmpnext:
  %jnext = add i64 %j, 1
  br label %cmploop
edges:
  %atstart = icmp eq i64 %i, 0
  br i1 %atstart, label %rightedge, label %leftedge
leftedge:
  %li = sub i64 %i, 1
  %lp = getelementptr i8, ptr %source, i64 %li
  %lc = load i8, ptr %lp
  %lident = call i1 @pj_ident_byte(i8 %lc)
  br i1 %lident, label %advance, label %rightedge
rightedge:
  %atend = icmp eq i64 %stop, %length
  br i1 %atend, label %yes, label %rightbyte
rightbyte:
  %rp = getelementptr i8, ptr %source, i64 %stop
  %rc = load i8, ptr %rp
  %rident = call i1 @pj_ident_byte(i8 %rc)
  br i1 %rident, label %advance, label %yes
advance:
  %inext = add i64 %i, 1
  br label %scan
yes:
  ret i1 true
no:
  ret i1 false
}

define internal ptr @pj_freeze(ptr %demand) {
entry:
  %d = call ptr @j_alloc_permanent(i64 24)
  %tag = call i32 @pj_tag(ptr %demand)
  %ismap = icmp eq i32 %tag, 6
  br i1 %ismap, label %map, label %scalar
scalar:
  switch i32 %tag, label %nonekind [ i32 2, label %topkind i32 3, label %shallowkind i32 5, label %eachkind ]
nonekind:
  store i32 0, ptr %d
  ret ptr %d
topkind:
  store i32 1, ptr %d
  ret ptr %d
shallowkind:
  store i32 3, ptr %d
  ret ptr %d
eachkind:
  store i32 4, ptr %d
  %element = call ptr @j_at(ptr %demand, i64 0)
  %elementplan = call ptr @pj_freeze(ptr %element)
  %eachp = getelementptr %PD, ptr %d, i32 0, i32 2
  store ptr %elementplan, ptr %eachp
  ret ptr %d
map:
  store i32 2, ptr %d
  %lp = getelementptr %V, ptr %demand, i32 0, i32 3
  %dp = getelementptr %V, ptr %demand, i32 0, i32 5
  %n = load i64, ptr %lp
  %data = load ptr, ptr %dp
  %countp = getelementptr %PD, ptr %d, i32 0, i32 1
  %n32 = trunc i64 %n to i32
  store i32 %n32, ptr %countp
  %bytes = mul i64 %n, 32
  %nonzero = icmp eq i64 %bytes, 0
  %allocbytes = select i1 %nonzero, i64 32, i64 %bytes
  %entries = call ptr @j_alloc_permanent(i64 %allocbytes)
  %entriesp = getelementptr %PD, ptr %d, i32 0, i32 2
  store ptr %entries, ptr %entriesp
  br label %loop
loop:
  %i = phi i64 [ 0, %map ], [ %next, %body ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %finish, label %body
body:
  %ki = mul i64 %i, 2
  %kp = getelementptr ptr, ptr %data, i64 %ki
  %k = load ptr, ptr %kp
  %vp = getelementptr ptr, ptr %kp, i64 1
  %v = load ptr, ptr %vp
  %klp = getelementptr %V, ptr %k, i32 0, i32 3
  %kdp = getelementptr %V, ptr %k, i32 0, i32 5
  %klen = load i64, ptr %klp
  %kdata = load ptr, ptr %kdp
  %kvaluelen = add i64 %klen, 49
  %kvalue = call ptr @j_alloc_permanent(i64 %kvaluelen)
  store i32 4, ptr %kvalue
  %kcopy = getelementptr i8, ptr %kvalue, i64 48
  call void @j_copy(ptr %kcopy, ptr %kdata, i64 %klen)
  %kvlenp = getelementptr %V, ptr %kvalue, i32 0, i32 3
  %kvdatap = getelementptr %V, ptr %kvalue, i32 0, i32 5
  store i64 %klen, ptr %kvlenp
  store ptr %kcopy, ptr %kvdatap
  %child = call ptr @pj_freeze(ptr %v)
  %e = getelementptr %PE, ptr %entries, i64 %i
  %enamep = getelementptr %PE, ptr %e, i32 0, i32 0
  %elenp = getelementptr %PE, ptr %e, i32 0, i32 1
  %echildp = getelementptr %PE, ptr %e, i32 0, i32 2
  store ptr %kcopy, ptr %enamep
  store i64 %klen, ptr %elenp
  store ptr %child, ptr %echildp
  %evaluep = getelementptr %PE, ptr %e, i32 0, i32 3
  store ptr %kvalue, ptr %evaluep
  %maskp = getelementptr %PD, ptr %d, i32 0, i32 3
  %mask = load i64, ptr %maskp
  %lenbit = and i64 %klen, 63
  %bit = shl i64 1, %lenbit
  %newmask = or i64 %mask, %bit
  store i64 %newmask, ptr %maskp
  %next = add i64 %i, 1
  br label %loop
finish:
  ret ptr %d
}

; The projection plan for a program, or null when every input must be parsed
; in full. %flags are the CLI input flags.
; Whether the program text mentions %word (a NUL-terminated name) as a word.
define i1 @j_program_mentions(ptr %source, i64 %length, ptr %word) {
entry:
  %r = call i1 @pj_has_word(ptr %source, i64 %length, ptr %word)
  ret i1 %r
}

define ptr @j_project_plan(ptr %ast, ptr %source, i64 %length, i32 %flags) {
entry:
  %modes = and i32 %flags, 17925
  %plainmode = icmp eq i32 %modes, 0
  br i1 %plainmode, label %words, label %none
words:
  %w1 = call i1 @pj_has_word(ptr %source, i64 %length, ptr @pj_word_input)
  %w2 = call i1 @pj_has_word(ptr %source, i64 %length, ptr @pj_word_inputs)
  %w3 = call i1 @pj_has_word(ptr %source, i64 %length, ptr @pj_word_def)
  %w4 = call i1 @pj_has_word(ptr %source, i64 %length, ptr @pj_word_import)
  %w5 = call i1 @pj_has_word(ptr %source, i64 %length, ptr @pj_word_include)
  %w12 = or i1 %w1, %w2
  %w34 = or i1 %w3, %w4
  %w1234 = or i1 %w12, %w34
  %anyword = or i1 %w1234, %w5
  br i1 %anyword, label %none, label %analyse
analyse:
  %top = call ptr @pj_top()
  %demand = call ptr @pj_demand(ptr %ast, ptr %top)
  %tag = call i32 @pj_tag(ptr %demand)
  %whole = icmp eq i32 %tag, 2
  br i1 %whole, label %none, label %freeze
freeze:
  %plan = call ptr @pj_freeze(ptr %demand)
  ret ptr %plan
none:
  ret ptr null
}

; True when the program is exactly `.`.
define i1 @j_program_identity(ptr %ast) {
entry:
  %absent = icmp eq ptr %ast, null
  br i1 %absent, label %no, label %check
check:
  %kind = load i32, ptr %ast
  %identity = icmp eq i32 %kind, 1
  ret i1 %identity
no:
  ret i1 false
}
