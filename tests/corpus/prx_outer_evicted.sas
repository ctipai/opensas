/* One argument of a PRX call compiles more than the 256 texts the pattern
   cache holds. The call's own pattern, given as text, would be evicted if it
   were resolved before that argument: each routine and function resolves it
   after its other arguments. A function's arguments are all evaluated
   before it runs, so its pattern is resolved after them by construction;
   the function lines pin the same output. Made-up data. */
%macro many(n);
  %do k = 1 %to &n; || put(prxmatch("/q&k.x/", src), 1.) %end;
%mend;
%macro manyn(n);
  %do k = 1 %to &n; + prxmatch("/w&k.x/", src) %end;
%mend;
/* Each of these matches, with a capture, and adds 0: a call that read the
   last match of one of them in place of its own pattern would see it. */
%macro manyp(n);
  %do k = 1 %to &n; + 0 * prxmatch("/(k)\d|p&k.x/", src) %end;
%mend;
data _null_;
  length src r $400;
  src = 'ab k12 x3 k13 zz';
  call prxchange('s/k(\d+)/K$1/', -1, trim(src) %many(300), r);
  put 'call prxchange: ' r=;
  call prxsubstr('/k(\d+)/', trim(src) %many(300), p, l);
  put 'call prxsubstr: ' p= l=;
  st = 1;
  call prxnext('/k(\d+)/', st, length(src) %manyn(300), src, p, l);
  put 'call prxnext: ' st= p= l=;
  call prxposn('/k(\d+)/', 1 %manyp(300), p, l);
  put 'call prxposn: ' p= l=;
  r = prxchange('s/k(\d+)/K$1/', -1, trim(src) %many(300));
  put 'prxchange: ' r=;
  m = prxmatch('/x(\d)/', trim(src) %many(300));
  put 'prxmatch: ' m=;
  g = prxposn('/k(\d+)/', 1 %manyn(300), src);
  put 'prxposn: ' g=;
run;
