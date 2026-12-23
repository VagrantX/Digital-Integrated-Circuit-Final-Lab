clear; clc;
N = 4096;
FRAC_BITS = 16;

% Store only the first half. RTL mirrors the rest and supplies w(N/2) = 1.
n = 0 : ceil(N / 2) - 1;
w = 0.5 - 0.5 * cos(2 * pi * n / N);

W = round(w * 2^FRAC_BITS);

src_dir = fileparts(fileparts(mfilename('fullpath')));
fid = fopen(fullfile(src_dir, 'hann_q16.mem'), 'w');
fprintf(fid, "%05X\n", W);
fclose(fid);
