/// Borrowed, zero-based compressed sparse column data.
module osqpd.matrix;

import c = osqpd.raw;
import std.math : isFinite;

static assert(is(c.OSQPFloat == double), "osqpd requires double-precision OSQP");
static assert(is(c.OSQPInt == int) || is(c.OSQPInt == long));
static assert(c.OSQPSettings.alignof >= double.alignof, "Use unpacked OSQP settings");

/// Index type from the installed osqp_configure.h.
alias Index = c.OSQPInt;
/// Use -infinity for absent lower bounds and infinity for absent upper bounds.
enum double infinity = c.OSQP_INFTY;

/// API failure, distinct from a mathematical outcome such as infeasibility.
final class OsqpException : Exception
{
    /// Zero for a wrapper check, otherwise the native return code.
    immutable Index nativeCode;

    private this(string message, Index code) @safe
    {
        super(message);
        nativeCode = code;
    }
}

/// Nonthrowing API result. Success has no diagnostic.
struct ApiStatus
{
    string message;
    Index nativeCode;

    bool ok() const @safe pure nothrow @nogc { return message is null && nativeCode == 0; }

    /// Throw on API failure.
    void check() const @safe
    {
        if (!ok) throw new OsqpException(message, nativeCode);
    }
}

/// A view borrows all three slices. Row indices must increase within each column.
struct CscView
{
    size_t rows, cols;
    const(Index)[] offsets, indices;
    const(double)[] values;

    ApiStatus validate(bool upper = false) const scope @safe pure nothrow @nogc
    {
        if (rows > Index.max || cols >= Index.max || values.length > Index.max ||
            cols == size_t.max)
            return ApiStatus("CSC size exceeds the native index range");
        if (offsets.length != cols + 1 || offsets[0] != 0)
            return ApiStatus("CSC needs cols + 1 offsets starting at zero");
        if (indices.length != values.length || offsets[$ - 1] != values.length)
            return ApiStatus("CSC final offset, index count and value count must agree");

        foreach (col; 0 .. cols)
        {
            const first = offsets[col], last = offsets[col + 1];
            if (last < first || last > values.length)
                return ApiStatus("CSC offsets must be nondecreasing and within storage");
            Index previous = -1;
            foreach (k; first .. last)
            {
                const row = indices[k];
                if (row <= previous || row >= rows)
                    return ApiStatus("CSC rows must be in range and strictly increasing");
                if (upper && row > col)
                    return ApiStatus("P must contain only its upper triangle");
                if (!isFinite(values[k]))
                    return ApiStatus("CSC values must be finite");
                previous = row;
            }
        }
        return ApiStatus.init;
    }
}

/// Minimize 0.5 x' P x + q' x subject to lower <= A x <= upper.
struct Problem
{
    CscView P;
    const(double)[] q;
    CscView A;
    const(double)[] lower, upper;

    ApiStatus validate() const scope @safe pure nothrow @nogc
    {
        const n = q.length, m = lower.length;
        if (!n || P.rows != n || P.cols != n || A.rows != m || A.cols != n)
            return ApiStatus("Expected nonempty q, square P and compatible A");
        // OSQP 1.0 forms a KKT matrix and may allocate a derivative RHS
        // of length 2 * (n + 2*m). Check before narrowing to OSQPInt.
        enum ulong limit = Index.max;
        if (n > limit / 2 || m > (limit / 2 - n) / 2 ||
            P.values.length > limit - n - m ||
            A.values.length > limit - n - m - P.values.length)
            return ApiStatus("Problem exceeds native workspace index range");
        auto status = P.validate(true);
        if (!status.ok) return status;
        status = A.validate();
        if (!status.ok) return status;
        if (!finite(q)) return ApiStatus("Linear cost must be finite");
        return checkBounds(lower, upper, m);
    }
}

package bool finite(scope const(double)[] data) @safe pure nothrow @nogc
{
    foreach (x; data)
        if (!isFinite(x)) return false;
    return true;
}

package ApiStatus checkBounds(scope const(double)[] lower, scope const(double)[] upper,
    size_t m) @safe pure nothrow @nogc
{
    if (lower.length != m || upper.length != m)
        return ApiStatus("Expected one lower and upper bound per row");
    foreach (i, l; lower)
    {
        const u = upper[i];
        if (!(l >= -infinity && l < infinity && u > -infinity && u <= infinity && l <= u))
            return ApiStatus("Invalid bounds or lower exceeds upper");
    }
    return ApiStatus.init;
}

@safe unittest
{
    import std.exception : assertThrown;
    auto P = CscView(2, 2, [0, 1, 3], [0, 0, 1], [4, 1, 2]);
    auto a = CscView(1, 2, [0, 0, 1], [0], [1]);
    auto p = Problem(P, [1, 1], a, [-infinity], [infinity]);
    assert(p.validate.ok);
    assert(!Problem.init.validate.ok);
    assert(!Problem(P, [1], a, [0], [1]).validate.ok);
    assert(!Problem(P, [1, double.nan], a, [0], [1]).validate.ok);
    assert(!Problem(P, [1, 1], a, [0], null).validate.ok);
    assert(!checkBounds([1], [0], 1).ok);
    assert(!checkBounds([double.nan], [0], 1).ok);
    assert(!checkBounds([0], [double.infinity], 1).ok);
    assert(!checkBounds([0], [double.nan], 1).ok);
    assertThrown!OsqpException(checkBounds([0], [-1], 1).check());

    foreach (bad; [
        CscView(size_t.max, size_t.max, null, null, null),
        CscView(2, 2, [0, 1], [0], [1]),
        CscView(2, 2, [1, 1, 1], [0], [1]),
        CscView(2, 2, [0, -1, 1], [0], [1]),
        CscView(2, 2, [0, 2, 1], [0], [1]),
        CscView(2, 2, [0, 0, 0], [0], [1]),
        CscView(2, 2, [0, 0, 1], null, [1]),
        CscView(2, 2, [0, 0, 1], [-1], [1]),
        CscView(2, 2, [0, 0, 1], [2], [1]),
        CscView(2, 2, [0, 0, 2], [1, 0], [1, 2]),
        CscView(2, 2, [0, 0, 2], [0, 0], [1, 2]),
        CscView(2, 2, [0, 0, 1], [1], [double.nan])])
        assert(!bad.validate.ok);
    auto lower = CscView(2, 2, [0, 1, 1], [1], [1]);
    assert(lower.validate.ok && !Problem(lower, p.q, a, p.lower, p.upper).validate.ok);
}
