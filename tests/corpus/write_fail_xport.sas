/* A transport file the run cannot write is an ERROR, never a clean exit: the
   member is not on disk and a caller trusting rc 0 would ship without it. The
   folder named is a regular file, so the write fails on any system. Made-up data.
   expect-rc: 2 */
libname o xport "tests/corpus/includes/xpt_v5_pair.xpt/o.xpt";
data o.a;
  x = 1;
run;
