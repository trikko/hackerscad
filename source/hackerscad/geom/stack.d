/// A stack in an array.
module hackerscad.geom.stack;

/// Takes the last item off `stack`, an array nobody else has a slice of, and
/// gives it. The next `~=` writes over it: after `stack = stack[0 .. $ - 1]`
/// it copied the whole array to a new one each time, and a surface of a
/// million triangles took minutes to walk.
T pop(T)(ref T[] stack)
{
    auto last = stack[$ - 1];
    stack = stack[0 .. $ - 1];
    stack.assumeSafeAppend();
    return last;
}

unittest
{
    auto s = [1, 2, 3];
    s ~= 4;
    auto at = s.ptr;
    assert(s.pop == 4 && s == [1, 2, 3]);
    s ~= 5;
    assert(s == [1, 2, 3, 5] && s.ptr is at);
}
