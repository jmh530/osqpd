/// Lifetime and operations of a native OSQP workspace.
module osqpd.solver;

import c = osqpd.raw;
import osqpd.matrix;
import std.math : isFinite;

// ImportC supplies the exact C signature, but no D effect attributes.
// These built-in OSQP calls neither invoke D callbacks nor use the D GC.
// They remain @system and can allocate through the native allocator.
private template native(alias fn)
{
    import std.traits : SetFunctionAttributes, functionAttributes, functionLinkage,
        FA = FunctionAttribute;
    alias F = typeof(&fn);
    alias Reviewed = SetFunctionAttributes!(F, functionLinkage!F,
        functionAttributes!F | FA.nogc | FA.nothrow_);
    enum native = cast(Reviewed) &fn;
}

/// Common controls, initialized to the installed header defaults.
struct Settings
{
    bool verbose = c.OSQP_VERBOSE != 0;
    bool polishing = c.OSQP_POLISHING != 0;
    bool warmStarting = c.OSQP_WARM_STARTING != 0;
    Index scaling = c.OSQP_SCALING;
    Index maxIterations = c.OSQP_MAX_ITER;
    double epsAbs = c.OSQP_EPS_ABS;
    double epsRel = c.OSQP_EPS_REL;
    double timeLimit = c.OSQP_TIME_LIMIT;

    private ApiStatus validate() const @safe pure nothrow @nogc
    {
        if (scaling < 0 || maxIterations <= 0 || maxIterations == Index.max)
            return ApiStatus("Invalid scaling or iteration count");
        if (!isFinite(epsAbs) || !isFinite(epsRel) || epsAbs < 0 || epsRel < 0 ||
            (epsAbs == 0 && epsRel == 0))
            return ApiStatus("Tolerances must be finite, nonnegative and not both zero");
        if (!isFinite(timeLimit) || timeLimit <= 0)
            return ApiStatus("Time limit must be positive and finite");
        return ApiStatus.init;
    }

    private c.OSQPSettings toNative() const nothrow @nogc
    {
        c.OSQPSettings result;
        native!(c.osqp_set_default_settings)(&result);
        result.verbose = verbose;
        result.polishing = polishing;
        result.warm_starting = warmStarting;
        result.scaling = scaling;
        result.max_iter = maxIterations;
        result.eps_abs = epsAbs;
        result.eps_rel = epsRel;
        result.time_limit = timeLimit;
        return result;
    }
}

// osqp_setup reads and copies the arrays. Only the C descriptor lacks
// const qualifiers. Never pass this borrowed descriptor to a freeing API.
private c.OSQPCscMatrix descriptor(const CscView a) nothrow @nogc
{
    c.OSQPCscMatrix result;
    native!(c.OSQPCscMatrix_set_data)(&result, cast(Index) a.rows, cast(Index) a.cols,
        cast(Index) a.values.length, cast(double*) a.values.ptr,
        cast(Index*) a.indices.ptr, cast(Index*) a.offsets.ptr);
    return result;
}

/// Single owner. Move with std.algorithm.mutation.move. Default state is closed.
struct Solver
{
    @disable this(this);
    private c.OSQPSolver* handle;
    private size_t n, m;

    this(scope const Problem problem, Settings settings = Settings.init) @safe
    {
        trySetup(problem, settings).check();
    }

    bool isOpen() const @safe nothrow @nogc { return handle !is null; }

    /// Initialize a closed solver. Inputs only need to live through this call.
    ApiStatus trySetup(scope const Problem problem, Settings settings = Settings.init)
        @trusted nothrow @nogc
    {
        import core.stdc.string : strcmp;
        if (isOpen) return ApiStatus("Solver is already open");
        auto status = problem.validate();
        if (!status.ok) return status;
        status = settings.validate();
        if (!status.ok) return status;
        if (strcmp(native!(c.osqp_version)(), "1.0.0") != 0)
            return ApiStatus("Expected OSQP 1.0.0");

        auto config = settings.toNative();
        auto P = descriptor(problem.P);
        auto A = descriptor(problem.A);
        auto code = native!(c.osqp_setup)(&handle, &P, problem.q.ptr, &A,
            problem.lower.ptr, problem.upper.ptr, A.m, P.n, &config);
        if (code != 0)
        {
            // OSQP publishes the handle before factorization can fail.
            close();
            return ApiStatus("OSQP setup failed", code);
        }
        n = problem.q.length;
        m = problem.lower.length;
        return ApiStatus.init;
    }

    /// Release the workspace immediately. Safe to repeat.
    void close() @trusted nothrow @nogc
    {
        if (handle) native!(c.osqp_cleanup)(handle);
        handle = null;
        n = m = 0;
    }

    ~this() @safe nothrow @nogc { close(); }
}

version (unittest)
{
    private Problem exampleProblem() @safe
    {
        return Problem(CscView(2, 2, [0, 1, 3], [0, 0, 1], [4, 1, 2]), [1, 1],
            CscView(3, 2, [0, 2, 4], [0, 1, 0, 2], [1, 1, 1, 1]),
            [1, 0, 0], [1, .7, .7]);
    }

    private Settings accurate() @safe
    {
        Settings settings;
        settings.verbose = false;
        settings.epsAbs = settings.epsRel = 1e-8;
        return settings;
    }
}

@safe unittest
{
    import std.algorithm.mutation : move;
    import std.exception : assertThrown;
    import std.traits : isCopyable;
    static assert(!isCopyable!Solver);
    Solver s;
    s.close();
    auto p = exampleProblem();
    auto settings = accurate();
    assert(s.trySetup(p, settings).ok);
    assert(!s.trySetup(p, settings).ok && s.isOpen);
    auto moved = move(s);
    assert(!s.isOpen && moved.isOpen);
    moved.close();
    moved.close();
    assert(!moved.isOpen);
    settings.maxIterations = 0;
    assertThrown!OsqpException(Solver(p, settings));
    settings = accurate();
    settings.epsRel = double.nan;
    assert(!s.trySetup(p, settings).ok && !s.isOpen);
    assert(!s.trySetup(Problem.init).ok);
    assert(s.trySetup(p, accurate()).ok);
}

unittest
{
    // A negative diagonal triggers a native failure after allocation.
    auto p = exampleProblem();
    p.P.values = [-100, 0, -100];
    Solver s;
    auto error = s.trySetup(p, accurate());
    assert(!error.ok && error.nativeCode == c.OSQP_NONCVX_ERROR && !s.isOpen);
    try { error.check(); assert(0); }
    catch (OsqpException e) { assert(e.nativeCode == error.nativeCode); }
    assert(s.trySetup(exampleProblem(), accurate()).ok);
}
