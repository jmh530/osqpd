/**
Describe a quadratic program with zero-based compressed sparse column (CSC)
matrices and D slices.

`CscView` and `Problem` borrow the input arrays. Keep the arrays alive and
unchanged while the solver reads them. Setup validates the problem and
copies it into native storage. Subsequent updates affect the open solver
and leave the original `Problem` unchanged.
*/
module osqpd.matrix;

import c = osqpd.raw;
import std.math : isFinite;

static assert(is(c.OSQPFloat == double), "osqpd requires double-precision OSQP");
static assert(is(c.OSQPInt == int) || is(c.OSQPInt == long));
static assert(c.OSQPSettings.alignof >= double.alignof, "Use unpacked OSQP settings");

/// Use this type for column offsets, row indices and matrix update positions.
/// It is `int` with 32-bit OSQP indices and `long` with 64-bit indices.
alias Index = c.OSQPInt;
/// OSQP's finite sentinel. Use `-infinity` for a missing lower bound and `infinity` for a missing upper bound.
enum double infinity = c.OSQP_INFTY;

/// An invalid argument, a closed solver or a native call failure. Infeasibility is a solve status.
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

/**
Outcome of a wrapper or native call. `ApiStatus.init` means success.

Check `ok` before reading any output. A successful solve call can still
report infeasibility or a limit through `SolveInfo.status`.
*/
struct ApiStatus
{
    /// Description of the failure, or null on success.
    string message;
    /// Return code from OSQP. Zero on success and for errors detected in D.
    Index nativeCode;

    /// Whether the call succeeded.
    bool ok() const @safe pure nothrow @nogc { return message is null && nativeCode == 0; }

    /// Throw `OsqpException` with this message and native code if the call failed.
    void check() const @safe
    {
        if (!ok) throw new OsqpException(message, nativeCode);
    }
}

/**
A sparse matrix stored one column at a time. The view borrows its three
slices. Copying the view shares the same storage.

For column j, read `indices` and `values` from `offsets[j]` up to, but
excluding, `offsets[j + 1]`. Equal offsets describe an empty column.
Use `validate(true)` for the upper triangle of P and `validate()` for A.
Keep an explicit zero wherever you may need a nonzero coefficient in a
later $(LINK2 solver.html#Solver.updateMatrices, matrix update).
*/
struct CscView
{
    /// Row count, including empty rows.
    size_t rows;
    /// Column count, including empty columns.
    size_t cols;
    /// Nondecreasing column offsets. Supply `cols + 1` entries from zero to `values.length`.
    const(Index)[] offsets;
    /// Zero-based row numbers in strictly increasing order within each column.
    const(Index)[] indices;
    /// One finite coefficient per row index. Explicit zeros occupy storage.
    const(double)[] values;

    /**
    Infer the column count from the offsets without copying or allocating.

    Params:
        rows = Number of rows in the matrix.
        offsets = Start of each column followed by the total entry count.
        indices = Row numbers in column order.
        values = Coefficients in the same order as the row numbers.
    Returns: A borrowed view. Validation takes place at setup or on request.
    */
    static CscView fromColumns(size_t rows, return scope const(Index)[] offsets,
        return scope const(Index)[] indices, return scope const(double)[] values)
        @safe pure nothrow @nogc
    {
        const cols = offsets.length ? offsets.length - 1 : 0;
        return CscView(rows, cols, offsets, indices, values);
    }

    /**
    Build a square diagonal view. One GC array supplies both offsets and
    row numbers. Keeping zeros lets you change those entries later.

    Params:
        values = Borrowed diagonal entries from top left to bottom right.
    Returns: A square view with one stored entry per column.
    Throws: `OsqpException` if the dimension exceeds the native index range.
    */
    static CscView diagonal(return scope const(double)[] values) @safe
    {
        const n = values.length;
        if (n >= Index.max || n == size_t.max)
            throw new OsqpException("Diagonal exceeds the native index range", 0);
        auto offsets = new Index[n + 1];
        foreach (i, ref entry; offsets) entry = cast(Index) i;
        return CscView(n, n, offsets, offsets[0 .. n], values);
    }

    /**
    Check dimensions, offsets, row order, entry counts and finite coefficients.

    Params:
        upper = Set to true for P to reject entries below the diagonal,
            including explicit zeros.
    Returns: Success or a description of the first invalid entry or dimension.
    */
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

/// Store the upper triangle of the symmetric matrix [[4, 1], [1, 2]].
@safe unittest
{
    auto p = CscView.fromColumns(2, [0, 1, 3], [0, 0, 1], [4, 1, 2]);
    assert(p.validate(true).ok);
    assert(p.values[p.offsets[1] .. p.offsets[2]] == [1, 2]);
}

// Check signed intermediate expressions before narrowing or adding counts.
private bool fitsWorkspace(ulong n, ulong m, ulong p, ulong a) @safe pure nothrow @nogc
{
    enum ulong limit = Index.max;
    // QDLDL iwork uses 3*(n+m), derivative RHS uses 2*(n+2*m).
    if (n > limit / 3 || m > limit / 3 - n || m > (limit / 2 - n) / 2)
        return false;
    // Upper bound on KKT entries, including the added diagonal.
    return p <= limit - n - m && a <= limit - n - m - p;
}

// The bundled AMD uses LONG_MAX for its long-index ordering even on Win64.
// Its workspace must fit strictly below both the index and allocation limits.
private enum ulong amdLimit = () {
    import core.stdc.config : c_long;
    import std.algorithm.comparison : min;
    return min(cast(ulong) Index.max, cast(ulong) c_long.max, size_t.max / Index.sizeof);
}();

private bool fitsOrdering(ulong dimension, ulong offDiagonal) @safe pure nothrow @nogc
{
    // AMD orders KKT + KKT' with the diagonal excluded. It reserves
    // nzaat + floor(nzaat/5) + 7*dimension entries.
    if (dimension > (amdLimit - 1) / 7 || offDiagonal > (amdLimit - 1) / 2)
        return false;
    const nzaat = 2 * offDiagonal;
    return nzaat + nzaat / 5 < amdLimit - 7 * dimension;
}

/**
Minimize `0.5 * x' P x + q' x` subject to `lower <= A x <= upper`.

There are n variables and m constraint rows. The slices are borrowed.
Set both bounds of a row to the same value for an equality. Ordinary
bounds must lie strictly between `-infinity` and `infinity`. Use those
finite sentinels for a missing lower or upper bound respectively.
For no constraints, use $(LINK2 #_Problem.unconstrained, Problem.unconstrained).
*/
struct Problem
{
    /// Upper triangle of the symmetric positive semidefinite n by n cost matrix.
    CscView P;
    /// Linear cost, one finite coefficient per variable. Its length n must be positive.
    const(double)[] q;
    /// Full m by n constraint matrix. Each row defines one linear expression.
    CscView A;
    /// One lower bound per row. Use `-infinity` for no lower bound.
    const(double)[] lower;
    /// One upper bound per row. Use `infinity` for no upper bound.
    const(double)[] upper;

    /**
    Describe an objective with no constraints. This allocates one GC array
    of zero offsets for the empty constraint matrix.

    Params:
        P = Borrowed upper triangle of the quadratic cost.
        q = Borrowed linear cost.
    Returns: A problem with zero constraint rows and empty bounds.
    Throws: `OsqpException` if the offset count exceeds the native index range.
    */
    static Problem unconstrained(return scope CscView P, return scope const(double)[] q)
        @safe
    {
        if (q.length >= Index.max || q.length == size_t.max)
            throw new OsqpException("Problem exceeds the native index range", 0);
        auto A = CscView(0, q.length, new Index[q.length + 1], null, null);
        return Problem(P, q, A, null, null);
    }

    /**
    Check the matrix structure, dimensions, workspace sizes, linear cost and
    bounds. Each lower bound must be at most its upper bound. IEEE infinities
    and NaNs are invalid. The caller must ensure that P is positive semidefinite.

    Returns: Success or the first validation error. Setup runs these checks automatically.
    */
    ApiStatus validate() const scope @safe pure nothrow @nogc
    {
        const n = q.length, m = lower.length;
        if (!n || P.rows != n || P.cols != n || A.rows != m || A.cols != n)
            return ApiStatus("Expected nonempty q, square P and compatible A");
        if (!fitsWorkspace(n, m, P.values.length, A.values.length))
            return ApiStatus("Problem exceeds native workspace index range");
        auto status = P.validate(true);
        if (!status.ok) return status;
        status = A.validate();
        if (!status.ok) return status;
        // Count P's diagonal only near the AMD limit. Sorted upper CSC
        // places a diagonal entry last in its column, even for stored zeros.
        ulong edges = cast(ulong) P.values.length + A.values.length;
        if (!fitsOrdering(n + m, edges))
        {
            foreach (col; 0 .. n)
            {
                const end = P.offsets[col + 1];
                if (end > P.offsets[col] && P.indices[end - 1] == col) --edges;
            }
            if (!fitsOrdering(n + m, edges))
                return ApiStatus("Problem exceeds native AMD ordering range");
        }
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

@safe nothrow @nogc unittest
{
    enum ulong limit = Index.max;
    assert(fitsWorkspace(limit / 3, 0, 0, 0));
    assert(!fitsWorkspace(limit / 3 + 1, 0, 0, 0));
    assert(!fitsWorkspace(limit / 3, 1, 0, 0));
    assert(fitsWorkspace(1, (limit / 2 - 1) / 2, 0, 0));
    assert(!fitsWorkspace(1, (limit / 2 - 1) / 2 + 1, 0, 0));
    assert(fitsWorkspace(1, 1, 1, limit - 3));
    assert(!fitsWorkspace(1, 1, 1, limit - 2));
    assert(!fitsWorkspace(ulong.max, 0, 0, 0));
    assert(!fitsWorkspace(1, 0, ulong.max, 0));
    enum dimension = (amdLimit - 1) / 7;
    assert(fitsOrdering(dimension, 0));
    assert(!fitsOrdering(dimension + 1, 0));
    // Five edges use exactly twelve entries including AMD's extra space.
    enum narrow = (amdLimit - 1 - 12) / 7;
    assert(fitsOrdering(narrow, 5));
    assert(!fitsOrdering(narrow + 1, 5));
    assert(!fitsOrdering(1, ulong.max));
}

@safe nothrow @nogc unittest
{
    Index[4] offsets = [0, 1, 1, 2];
    Index[2] indices = [0, 1];
    double[2] values = [1, 2];
    auto a = CscView.fromColumns(2, offsets[], indices[], values[]);
    assert(a.cols == 3 && a.validate.ok);
    values[1] = 4;
    assert(a.values[1] == 4);
    assert(!CscView.fromColumns(0, null, null, null).validate.ok);
}

@safe unittest
{
    double[3] values = [2, 0, 1];
    auto a = CscView.diagonal(values[]);
    assert(a.validate(true).ok && a.offsets == [0, 1, 2, 3]);
    assert(a.indices == [0, 1, 2] && a.values.length == 3);
    values[1] = 3;
    assert(a.values[1] == 3);
    auto p = Problem.unconstrained(a, [0, 0, 0]);
    assert(p.validate.ok && p.A.rows == 0 && p.A.offsets == [0, 0, 0, 0]);
    assert(!Problem.unconstrained(a, [1]).validate.ok);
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
