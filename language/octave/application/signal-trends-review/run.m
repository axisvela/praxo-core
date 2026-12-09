here = fileparts(mfilename('fullpath'));
language = fileparts(fileparts(fileparts(here)));
addpath(fullfile(language, 'matlab-octave-core'));
addpath(fullfile(language, 'matlab', 'application', 'signal-trends-review'));
signal_trends_review();
