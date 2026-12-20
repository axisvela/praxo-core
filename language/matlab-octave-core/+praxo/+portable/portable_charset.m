function result = portable_charset(op, left, right)
if nargin < 2
    left = [];
end
if nargin < 3
    right = [];
end
switch op
    case 'empty'
        result = zeros(0, 2);
    case 'single'
        result = [left left];
    case 'union'
        result = union_ranges(left, right);
    case 'complement'
        result = complement_ranges(left);
    case 'overlaps'
        result = ranges_overlap(left, right);
    otherwise
        error('praxo:schema', 'Invalid pattern');
end
end

function result = union_ranges(left, right)
if isempty(left)
    result = right;
    return;
end
if isempty(right)
    result = left;
    return;
end
ranges = sortrows([left; right], 1);
result = zeros(0, 2);
current = ranges(1, :);
for i = 2:size(ranges, 1)
    if ranges(i, 1) <= current(2) + 1
        if ranges(i, 2) > current(2)
            current(2) = ranges(i, 2);
        end
    else
        result(end + 1, :) = current;
        current = ranges(i, :);
    end
end
result(end + 1, :) = current;
end

function result = complement_ranges(ranges)
maximum = 1114111;
ranges = union_ranges(ranges, ranges);
result = zeros(0, 2);
if isempty(ranges)
    result = [0 maximum];
    return;
end
cursor = 0;
for i = 1:size(ranges, 1)
    if ranges(i, 1) > cursor
        result(end + 1, :) = [cursor ranges(i, 1) - 1];
    end
    if ranges(i, 2) + 1 > cursor
        cursor = ranges(i, 2) + 1;
    end
end
if cursor <= maximum
    result(end + 1, :) = [cursor maximum];
end
end

function result = ranges_overlap(left, right)
result = false;
if isempty(left) || isempty(right)
    return;
end
for i = 1:size(left, 1)
    for j = 1:size(right, 1)
        if left(i, 1) <= right(j, 2) && right(j, 1) <= left(i, 2)
            result = true;
            return;
        end
    end
end
end
