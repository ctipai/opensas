/* D-037: each file here (made-up data) is a valid member with bytes added
   after it, as a text-mode transfer adds them: a LF or a CR LF after a
   text-only member, a LF after a member of 1-byte text records, and a LF
   after a member with a numeric column. Each reads the rows the reader
   before D-037 read: line ends after a text-only member's last 80-byte
   record are left out (never 81 records with the LF as the last), and a
   member with a numeric column is read as before. NOSYNTAXCHECK keeps every
   step running if one fails, so each file is checked on its own.
   expect-rc: 0 */
options nosyntaxcheck;
libname a xport "tests/corpus/includes/xpt_text_lf.xpt";
libname b xport "tests/corpus/includes/xpt_text_crlf.xpt";
libname c xport "tests/corpus/includes/xpt_text1_lf.xpt";
libname d xport "tests/corpus/includes/xpt_num_lf.xpt";
data _null_; set a.txt nobs=n; if _n_ = 1 then put 'a ' n=; run;
data _null_; set b.txt nobs=n; if _n_ = 1 then put 'b ' n=; run;
data _null_; set c.txt nobs=n; if _n_ = 1 then put 'c ' n=; run;
data _null_; set d.m nobs=n; if _n_ = 1 then put 'd ' n=; run;
