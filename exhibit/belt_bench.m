function out = belt_bench(varargin)
% BELT_BENCH  The belt bench dashboard. It now lives in survive_the_vent.m as its dev mode; this opens it,
% so belt_bench(...) still works as before (same options).
dash = survive_the_vent("dev", varargin{:});
if nargout > 0
    out = dash;
end
end
