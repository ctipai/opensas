/* D-037: every record of a transport file is 80 bytes, so a member's data
   is a whole number of them. Each file here (made-up data) is a valid
   member with bytes added after it, as a text-mode transfer adds them: a LF
   or a CR LF after a text-only member, a LF after a member of 1-byte text
   records (which read 81 records, the last holding the LF), and a LF after a
   member with a numeric column (which read silently or failed depending on
   its padding). Each is an ERROR naming the file and the length, never a
   row count read from those bytes: no step prints. NOSYNTAXCHECK runs every
   step after the first ERROR, so each file is checked on its own.
   expect-rc: 1 */
options nosyntaxcheck;
libname a xport "tests/corpus/includes/xpt_text_lf.xpt";
libname b xport "tests/corpus/includes/xpt_text_crlf.xpt";
libname c xport "tests/corpus/includes/xpt_text1_lf.xpt";
libname d xport "tests/corpus/includes/xpt_num_lf.xpt";
data _null_; set a.txt nobs=n; if _n_ = 1 then put 'a ' n=; run;
data _null_; set b.txt nobs=n; if _n_ = 1 then put 'b ' n=; run;
data _null_; set c.txt nobs=n; if _n_ = 1 then put 'c ' n=; run;
data _null_; set d.m nobs=n; if _n_ = 1 then put 'd ' n=; run;
