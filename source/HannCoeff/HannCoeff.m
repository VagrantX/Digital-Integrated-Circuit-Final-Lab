clear; clc;
N = 4096;
FRAC_BITS = 16;

n = 0 : N - 1;
w = 0.5 - 0.5 * cos(2 * pi * n / 4096);

W = round(w * 2^FRAC_BITS);

fid = fopen('hann_q16.mem', 'w');
fprintf(fid, "%05X\n", W);
fclose(fid);
