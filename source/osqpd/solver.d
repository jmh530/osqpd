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

// Named constants avoid a DMD 2.114 -g / MSVC 14.35 enum debug-info crash.
/// Termination is separate from failure of the API call.
struct SolveStatus
{
    Index code = c.OSQP_UNSOLVED;
    enum unsolved = SolveStatus(c.OSQP_UNSOLVED);
    enum solved = SolveStatus(c.OSQP_SOLVED);
    enum solvedInaccurate = SolveStatus(c.OSQP_SOLVED_INACCURATE);
    enum primalInfeasible = SolveStatus(c.OSQP_PRIMAL_INFEASIBLE);
    enum primalInfeasibleInaccurate = SolveStatus(c.OSQP_PRIMAL_INFEASIBLE_INACCURATE);
    enum dualInfeasible = SolveStatus(c.OSQP_DUAL_INFEASIBLE);
    enum dualInfeasibleInaccurate = SolveStatus(c.OSQP_DUAL_INFEASIBLE_INACCURATE);
    enum maxIterations = SolveStatus(c.OSQP_MAX_ITER_REACHED);
    enum timeLimit = SolveStatus(c.OSQP_TIME_LIMIT_REACHED);
    enum nonConvex = SolveStatus(c.OSQP_NON_CVX);
    enum interrupted = SolveStatus(c.OSQP_SIGINT);

    string toString() const @safe pure nothrow @nogc
    {
        switch (code)
        {
            case solved.code: return "solved";
            case solvedInaccurate.code: return "solved inaccurate";
            case primalInfeasible.code: return "primal infeasible";
            case primalInfeasibleInaccurate.code: return "primal infeasible inaccurate";
            case dualInfeasible.code: return "dual infeasible";
            case dualInfeasibleInaccurate.code: return "dual infeasible inaccurate";
            case maxIterations.code: return "maximum iterations reached";
            case timeLimit.code: return "time limit reached";
            case nonConvex.code: return "non-convex";
            case interrupted.code: return "interrupted";
            case unsolved.code: return "unsolved";
            default: return "unknown";
        }
    }
}

struct PolishStatus
{
    Index code = c.OSQP_POLISH_NOT_PERFORMED;
    enum notPerformed = PolishStatus(c.OSQP_POLISH_NOT_PERFORMED);
    enum success = PolishStatus(c.OSQP_POLISH_SUCCESS);
    enum failed = PolishStatus(c.OSQP_POLISH_FAILED);
    enum linearSystemError = PolishStatus(c.OSQP_POLISH_LINSYS_ERROR);
    enum noActiveSet = PolishStatus(c.OSQP_POLISH_NO_ACTIVE_SET_FOUND);
}

/// Scalar diagnostics, independent of solver lifetime.
struct SolveInfo
{
    SolveStatus status;
    PolishStatus polishing;
    Index iterations;
    double objective, primalResidual, dualResidual;

    bool hasPrimalCertificate() const @safe pure nothrow @nogc
    {
        return status == SolveStatus.primalInfeasible ||
            status == SolveStatus.primalInfeasibleInaccurate;
    }

    bool hasDualCertificate() const @safe pure nothrow @nogc
    {
        return status == SolveStatus.dualInfeasible ||
            status == SolveStatus.dualInfeasibleInaccurate;
    }

    /// Includes the final iterate on a time or iteration limit.
    bool hasIterate() const @safe pure nothrow @nogc
    {
        return status == SolveStatus.solved || status == SolveStatus.solvedInaccurate ||
            status == SolveStatus.maxIterations || status == SolveStatus.timeLimit;
    }
}

/// GC-owned snapshot. Only the vectors applicable to this status are populated.
struct SolveResult
{
    SolveInfo info;
    alias info this;
    double[] x, y;
    double[] primalCertificate, dualCertificate;
}

/// Solve once and release all native resources before returning.
SolveResult solve(scope const Problem problem, Settings settings = Settings.init) @safe
{
    auto solver = Solver(problem, settings);
    return solver.solve();
}

ApiStatus trySolve(scope const Problem problem, out SolveResult result,
    Settings settings = Settings.init) @safe nothrow
{
    Solver solver;
    auto status = solver.trySetup(problem, settings);
    if (!status.ok) return status;
    return solver.trySolve(result);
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

    private ApiStatus run(out SolveInfo info) @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        auto code = native!(c.osqp_solve)(handle);
        if (code != 0) return ApiStatus("OSQP solve failed", code);
        const data = handle.info;
        info.status = SolveStatus(data.status_val);
        // OSQP 1.0 does not clear a previous polish status when skipping polish.
        if (info.status == SolveStatus.solved)
            info.polishing = PolishStatus(data.status_polish);
        info.iterations = data.iter;
        info.objective = data.obj_val;
        info.primalResidual = data.prim_res;
        info.dualResidual = data.dual_res;
        return ApiStatus.init;
    }

    /// Solve and copy just the applicable native arrays into independent storage.
    SolveResult solve() @safe
    {
        SolveResult result;
        trySolve(result).check();
        return result;
    }

    ApiStatus trySolve(out SolveResult result) @trusted nothrow
    {
        auto status = run(result.info);
        if (!status.ok) return status;
        const solution = handle.solution;
        if (result.hasIterate)
        {
            result.x = solution.x[0 .. n].dup;
            if (m) result.y = solution.y[0 .. m].dup;
        }
        else if (result.hasPrimalCertificate)
            result.primalCertificate = solution.prim_inf_cert[0 .. m].dup;
        else if (result.hasDualCertificate)
            result.dualCertificate = solution.dual_inf_cert[0 .. n].dup;
        return status;
    }

    /// Use disjoint n- and m-element buffers. On primal infeasibility only y
    /// receives the certificate. On dual infeasibility only x receives it.
    SolveInfo solveInto(scope double[] x, scope double[] y) @safe
    {
        SolveInfo info;
        trySolveInto(x, y, info).check();
        return info;
    }

    ApiStatus trySolveInto(scope double[] x, scope double[] y, out SolveInfo info)
        @trusted nothrow @nogc
    {
        import std.array : overlap;
        if (!isOpen) return ApiStatus("Solver is closed");
        if (x.length != n || y.length != m || (m && overlap(x, y).length))
            return ApiStatus("Expected disjoint primal and dual buffers of exact size");
        auto status = run(info);
        if (!status.ok) return status;
        const solution = handle.solution;
        if (info.hasIterate)
        {
            x[] = solution.x[0 .. n];
            if (m) y[] = solution.y[0 .. m];
        }
        else if (info.hasPrimalCertificate)
            y[] = solution.prim_inf_cert[0 .. m];
        else if (info.hasDualCertificate)
            x[] = solution.dual_inf_cert[0 .. n];
        return status;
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

@safe unittest
{
    import std.math : abs;
    auto p = exampleProblem();
    auto settings = accurate();
    auto result = solve(p, settings);
    assert(result.status == SolveStatus.solved && result.iterations > 0);
    assert(abs(result.x[0] - .3) < 1e-6 && abs(result.x[1] - .7) < 1e-6);
    assert(abs(result.objective - 1.88) < 1e-6 && result.y.length == 3);
    assert(result.primalResidual < 1e-6 && result.dualResidual < 1e-6);
    assert(result.polishing == PolishStatus.notPerformed);
    assert(!result.primalCertificate.length && !result.dualCertificate.length);
    settings.maxIterations = 1;
    assert(trySolve(p, result, settings).ok);
    assert(result.status == SolveStatus.maxIterations && result.x.length == 2);
    assert(!trySolve(Problem.init, result).ok && !result.x.length);
}

@safe unittest
{
    import std.math : abs;
    auto p = Problem(CscView(1, 1, [0, 1], [0], [2]), [-4],
        CscView(0, 1, [0, 0], null, null), null, null);
    auto result = solve(p, accurate());
    assert(result.status == SolveStatus.solved && result.y.length == 0);
    assert(abs(result.x[0] - 2) < 1e-6 && abs(result.objective + 4) < 1e-6);
    p.P = CscView(1, 1, [0, 0], null, null);
    auto unbounded = solve(p, accurate());
    assert(unbounded.hasDualCertificate && unbounded.dualCertificate[0] > .99);
    assert(!unbounded.x.length && !unbounded.y.length);
}

@safe unittest
{
    import std.exception : assertThrown;
    import std.math : abs;
    Solver s;
    assertThrown!OsqpException(s.solve());
    double[3] data;
    SolveInfo info;
    assert(!s.trySolveInto(data[], null, info).ok);
    auto p = exampleProblem();
    auto settings = accurate();
    settings.polishing = true;
    assert(s.trySetup(p, settings).ok);
    assert(!s.trySolveInto(data[0 .. 2], data[], info).ok);
    assertThrown!OsqpException(s.solveInto(null, data[]));
    double[2] x;
    info = s.solveInto(x[], data[]);
    assert(info.status == SolveStatus.solved && info.polishing == PolishStatus.success);
    assert(abs(x[0] - .3) < 1e-7);
    p.lower = [1, .6, .6];
    auto result = solve(p, settings);
    assert(result.hasPrimalCertificate && result.primalCertificate.length == 3);
    assert(!result.x.length && !result.y.length && !result.dualCertificate.length);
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
