/* A FILE the step cannot write is an ERROR, never a clean exit. The folder
   named is a regular file, so the write fails on any system. Made-up data.
   expect-rc: 1 */
data _null_;
  file "tests/corpus/includes/xpt_v5_pair.xpt/out.txt";
  put "made-up line";
run;
