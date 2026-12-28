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
    /// Whether the installed OSQP 1.0.0 build can enforce a time limit.
    enum bool supportsTimeLimit = () {
        // ImportC omits valueless macros. Check the generated CMake directive.
        import std.string : splitLines, strip;
        foreach (line; import("osqp_configure.h").splitLines)
            if (line.strip == "#define OSQP_ENABLE_PROFILING") return true;
        return false;
    }();

    bool verbose = c.OSQP_VERBOSE != 0;
    bool polishing = c.OSQP_POLISHING != 0;
    bool warmStarting = c.OSQP_WARM_STARTING != 0;
    Index scaling = c.OSQP_SCALING;
    Index maxIterations = c.OSQP_MAX_ITER;
    double epsAbs = c.OSQP_EPS_ABS;
    double epsRel = c.OSQP_EPS_REL;
    /// Seconds. Only the native default is accepted without profiling.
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
        static if (!supportsTimeLimit)
            if (timeLimit != c.OSQP_TIME_LIMIT)
                return ApiStatus("A time limit requires OSQP_ENABLE_PROFILING");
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

/// Termination is separate from failure of the API call.
enum SolveStatus : Index
{
    unsolved = c.OSQP_UNSOLVED,
    solved = c.OSQP_SOLVED,
    solvedInaccurate = c.OSQP_SOLVED_INACCURATE,
    primalInfeasible = c.OSQP_PRIMAL_INFEASIBLE,
    primalInfeasibleInaccurate = c.OSQP_PRIMAL_INFEASIBLE_INACCURATE,
    dualInfeasible = c.OSQP_DUAL_INFEASIBLE,
    dualInfeasibleInaccurate = c.OSQP_DUAL_INFEASIBLE_INACCURATE,
    maxIterations = c.OSQP_MAX_ITER_REACHED,
    timeLimit = c.OSQP_TIME_LIMIT_REACHED,
    nonConvex = c.OSQP_NON_CVX,
    /// Native status. OSQP 1.0.0 returns an API error on interruption.
    interrupted = c.OSQP_SIGINT
}

enum PolishStatus : Index
{
    notPerformed = c.OSQP_POLISH_NOT_PERFORMED,
    success = c.OSQP_POLISH_SUCCESS,
    failed = c.OSQP_POLISH_FAILED,
    linearSystemError = c.OSQP_POLISH_LINSYS_ERROR,
    noActiveSet = c.OSQP_POLISH_NO_ACTIVE_SET_FOUND
}

/// Scalar diagnostics, independent of solver lifetime.
struct SolveInfo
{
    SolveStatus status;
    PolishStatus polishing;
    /// Native count. A time limit can stop on the first step and report zero.
    Index iterations;
    /// Native objective, or NaN for nonconvex termination.
    double objective;
    double primalResidual, dualResidual;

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

/// Solve once using caller storage. The vectors follow Solver.solveInto.
SolveInfo solveInto(scope const Problem problem, scope double[] x, scope double[] y,
    Settings settings = Settings.init) @safe
{
    SolveInfo info;
    trySolveInto(problem, x, y, info, settings).check();
    return info;
}

/// Use stack or preallocated arrays without D GC allocation, including setup.
ApiStatus trySolveInto(scope const Problem problem, scope double[] x, scope double[] y,
    out SolveInfo info, Settings settings = Settings.init) @safe nothrow @nogc
{
    Solver solver;
    auto status = solver.trySetup(problem, settings);
    if (!status.ok) return status;
    return solver.trySolveInto(x, y, info);
}

/// Single owner. Move with std.algorithm.mutation.move. Default state is closed.
struct Solver
{
    @disable this(this);
    private c.OSQPSolver* handle;
    private size_t n, m;
    private size_t pCount, aCount;

    this(scope const Problem problem, Settings settings = Settings.init) @safe
    {
        trySetup(problem, settings).check();
    }

    bool isOpen() const @safe nothrow @nogc { return handle !is null; }

    /// Required length of the primal buffer, or zero when closed.
    size_t variableCount() const @safe pure nothrow @nogc { return n; }

    /// Required length of the dual buffer, or zero when closed.
    size_t constraintCount() const @safe pure nothrow @nogc { return m; }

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
        pCount = problem.P.values.length;
        aCount = problem.A.values.length;
        return ApiStatus.init;
    }

    /// Replace the entire linear cost without rebuilding the workspace.
    void updateCost(scope const(double)[] q) @safe
    {
        tryUpdateCost(q).check();
    }

    ApiStatus tryUpdateCost(scope const(double)[] q) @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (q.length != n || !finite(q)) return ApiStatus("Invalid linear cost");
        return updated(native!(c.osqp_update_data_vec)(handle, q.ptr, null, null));
    }

    /// Replace both bounds together so ordering can be checked before the call.
    void updateBounds(scope const(double)[] lower, scope const(double)[] upper) @safe
    {
        tryUpdateBounds(lower, upper).check();
    }

    ApiStatus tryUpdateBounds(scope const(double)[] lower, scope const(double)[] upper)
        @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        auto status = checkBounds(lower, upper, m);
        if (!status.ok || !m) return status;
        return updated(native!(c.osqp_update_data_vec)(handle, null, lower.ptr, upper.ptr));
    }

    /// Replace all P and A coefficients in their original CSC order.
    /// The pattern stays fixed and P must remain positive semidefinite.
    void updateMatrices(scope const(double)[] pValues, scope const(double)[] aValues) @safe
    {
        tryUpdateMatrices(pValues, aValues).check();
    }

    ApiStatus tryUpdateMatrices(scope const(double)[] pValues, scope const(double)[] aValues)
        @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (pValues.length != pCount || aValues.length != aCount ||
            !finite(pValues) || !finite(aValues))
            return ApiStatus("Expected finite values for the original P and A patterns");
        return updated(native!(c.osqp_update_data_mat)(handle,
            pCount ? pValues.ptr : null, null, cast(Index) pCount,
            aCount ? aValues.ptr : null, null, cast(Index) aCount));
    }

    // A failed native refactorization may have already modified the workspace.
    private ApiStatus updated(Index code) @safe nothrow @nogc
    {
        if (!code) return ApiStatus.init;
        close();
        return ApiStatus("OSQP update failed and the workspace was closed", code);
    }

    /// Supply a primal start, a dual start, or both. Enables native warm starting.
    void warmStart(scope const(double)[] x, scope const(double)[] y = null) @safe
    {
        tryWarmStart(x, y).check();
    }

    ApiStatus tryWarmStart(scope const(double)[] x, scope const(double)[] y = null)
        @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if ((!x.length && !y.length) || (x.length && x.length != n) ||
            (y.length && y.length != m) || !finite(x) || !finite(y))
            return ApiStatus("Invalid warm start");
        // Even a zero-length slice may have a non-null pointer.
        auto code = native!(c.osqp_warm_start)(handle,
            x.length ? x.ptr : null, y.length ? y.ptr : null);
        if (code) return ApiStatus("OSQP warm start failed", code);
        return ApiStatus.init;
    }

    /// Reset iterates to zero without changing the warm-start setting.
    void coldStart() @safe
    {
        tryColdStart().check();
    }

    ApiStatus tryColdStart() @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        native!(c.osqp_cold_start)(handle);
        return ApiStatus.init;
    }

    private ApiStatus run(alias solveNative = c.osqp_solve)(out SolveInfo info)
        @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        // OSQP 1.0 only reports an iteration limit from OSQP_UNSOLVED.
        // A solve without intervening data updates can inherit the last
        // status. An empty vector update resets info without refactoring.
        if (handle.info.status_val != c.OSQP_UNSOLVED)
        {
            auto reset = updated(native!(c.osqp_update_data_vec)(handle, null, null, null));
            if (!reset.ok) return reset;
        }
        const code = native!solveNative(handle);
        if (code != 0)
        {
            // Adaptive rho can fail while rewriting the factorization.
            // OSQP 1.0 returns the same error code for an interrupt.
            close();
            return ApiStatus("OSQP solve failed and the workspace was closed", code);
        }
        const data = handle.info;
        info.status = cast(SolveStatus) data.status_val;
        // OSQP 1.0 does not clear a previous polish status when skipping polish.
        if (info.status == SolveStatus.solved)
            info.polishing = cast(PolishStatus) data.status_polish;
        info.iterations = data.iter;
        // OSQP 1.0.0 casts the integer 0x7fc00000 to a finite OSQPFloat.
        info.objective = info.status == SolveStatus.nonConvex ? double.nan : data.obj_val;
        info.primalResidual = data.prim_res;
        info.dualResidual = data.dual_res;
        return ApiStatus.init;
    }

    /// Solve into independent storage. A native solve error closes the workspace.
    SolveResult solve() @safe
    {
        SolveResult result;
        trySolve(result).check();
        return result;
    }

    /// On API failure result is empty. Check result.status on success.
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

    /// On API failure leave both buffers untouched and reset info.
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
    void close() scope @trusted nothrow @nogc
    {
        if (handle) native!(c.osqp_cleanup)(handle);
        handle = null;
        n = m = pCount = aCount = 0;
    }

    ~this() scope @safe nothrow @nogc { close(); }
}

@safe unittest
{
    // Simulate osqp_solve exiting before it refreshes an earlier solution.
    static Index failedSolve(c.OSQPSolver*) @safe nothrow @nogc { return 1; }
    auto p = exampleProblem();
    auto solver = Solver(p, accurate());
    auto info = solver.solve().info;
    assert(info.status == SolveStatus.solved);
    auto failure = solver.run!failedSolve(info);
    assert(!failure.ok && failure.nativeCode == 1 && !solver.isOpen);
    assert(info.status == SolveStatus.unsolved);
    assert(!solver.variableCount && !solver.constraintCount);
    SolveResult result;
    assert(!solver.trySolve(result).ok);
    assert(solver.trySetup(p, accurate()).ok);
    assert(solver.solve().status == SolveStatus.solved);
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

@safe unittest
{
    import std.algorithm.mutation : move;
    import std.exception : assertThrown;
    import std.math : abs;
    SolveResult original, infeasible;
    {
        auto p = exampleProblem();
        auto settings = accurate();
        settings.polishing = true;
        auto source = Solver(p, settings);
        original = source.solve();
        auto solver = move(source);
        assert(!source.tryUpdateCost(p.q).ok);
        assert(!source.tryUpdateBounds(p.lower, p.upper).ok);
        assert(!source.tryWarmStart(original.x).ok);
        assertThrown!OsqpException(source.coldStart());

        solver.updateCost([0, 1]);
        solver.warmStart(original.x, original.y);
        auto changed = solver.solve();
        assert(abs(changed.x[0] - .5) < 1e-6 && abs(changed.x[1] - .5) < 1e-6);
        assert(abs(changed.objective - 1.5) < 1e-6);
        assert(!solver.tryUpdateCost([1]).ok);
        assert(!solver.tryUpdateCost([double.infinity, 1]).ok);
        assert(!solver.tryUpdateBounds([1, 0, 1], p.upper).ok);
        assertThrown!OsqpException(solver.updateBounds(null, p.upper));
        assert(!solver.tryWarmStart(null).ok);
        assert(!solver.tryWarmStart([1]).ok && !solver.tryWarmStart(null, [1]).ok);
        assert(!solver.tryWarmStart([1, double.nan]).ok);
        solver.warmStart(changed.x);
        solver.warmStart(changed.x[1 .. 1], changed.y);
        assert(abs(solver.solve().objective - 1.5) < 1e-6);

        solver.coldStart();
        solver.updateBounds([1, .6, .6], p.upper);
        infeasible = solver.solve();
        assert(infeasible.status == SolveStatus.primalInfeasible);
        assert(infeasible.polishing == PolishStatus.notPerformed);
        double[2] x = 42;
        double[3] y;
        auto info = solver.solveInto(x[], y[]);
        assert(info.hasPrimalCertificate && x[0] == 42 && abs(y[0]) > .9);
        solver.updateBounds(p.lower, p.upper);
        solver.updateCost(p.q);
        assert(abs(solver.solve().objective - 1.88) < 1e-6);
    }
    assert(abs(original.x[0] - .3) < 1e-6 && abs(original.y[2]) > .1);
    assert(abs(infeasible.primalCertificate[0]) > .9);
}

@safe nothrow @nogc unittest
{
    // All input arrays may be stack-allocated and reused after setup.
    Index[2] offsets = [0, 1];
    Index[1] row = [0];
    double[1] coeff = [1], q = [-2], lower = [0], upper = [1];
    auto a = CscView(1, 1, offsets[], row[], coeff[]);
    auto p = Problem(a, q[], a, lower[], upper[]);
    Solver s;
    Settings settings;
    settings.verbose = false;
    assert(s.trySetup(p, settings).ok);
    coeff[0] = q[0] = upper[0] = 0;
    SolveInfo info;
    double[1] x, y;
    assert(s.trySolveInto(x[], y[], info).ok && x[0] > .99);
    foreach (i; 0 .. 100)
    {
        q[0] = i % 2 ? -2 : 1;
        assert(s.tryUpdateCost(q[]).ok);
        assert(s.tryWarmStart(x[], y[]).ok);
        assert(s.trySolveInto(x[], y[], info).ok && info.status == SolveStatus.solved);
        assert(i % 2 ? x[0] > .99 : x[0] < .01);
    }
    assert(s.tryColdStart().ok);
    upper[0] = 3;
    assert(s.tryUpdateBounds(lower[], upper[]).ok);
    s.close();
}

@safe unittest
{
    import std.math : abs;
    auto a = CscView(1, 1, [0, 1], [0], [1]);
    auto p = Problem(a, [-2], a, [0], [1]);
    auto s = Solver(p, accurate());
    assert(!s.tryUpdateMatrices(null, [1]).ok);
    assert(!s.tryUpdateMatrices([1], [1, 2]).ok);
    assert(!s.tryUpdateMatrices([double.nan], [1]).ok);
    assert(abs(s.solve().x[0] - 1) < 1e-6);
    s.updateMatrices([4], [1]);
    assert(abs(s.solve().x[0] - .5) < 1e-6);
    s.updateMatrices([4], [4]);
    assert(abs(s.solve().x[0] - .25) < 1e-6);
    auto failed = s.tryUpdateMatrices([-10], [0]);
    assert(!failed.ok && failed.nativeCode != 0 && !s.isOpen);
    assert(!s.tryUpdateMatrices([1], [1]).ok);
    assert(s.trySetup(p, accurate()).ok);
    assert(abs(s.solve().x[0] - 1) < 1e-6);
}

@safe unittest
{
    import std.exception : assertThrown;
    auto p = Problem.unconstrained(CscView.diagonal([1]), [-1]);
    auto settings = accurate();
    Solver solver;
    settings.timeLimit = 0;
    assert(!solver.trySetup(p, settings).ok);
    settings.timeLimit = double.nan;
    assert(!solver.trySetup(p, settings).ok);
    settings.timeLimit = 1e-15;
    static if (Settings.supportsTimeLimit)
    {
        assert(solver.trySetup(p, settings).ok);
        auto result = solver.solve();
        assert(result.status == SolveStatus.timeLimit && result.hasIterate);
        assert(result.x.length == 1 && solver.isOpen);
    }
    else
    {
        auto status = solver.trySetup(p, settings);
        assert(!status.ok && status.nativeCode == 0 && !solver.isOpen);
        assertThrown!OsqpException(solve(p, settings));
        assert(solver.trySetup(p, accurate()).ok);
        assert(solver.solve().status == SolveStatus.solved);
    }
}

@safe unittest
{
    import std.math : isNaN;
    // Extreme scaling makes OSQP 1.0.0 report diverging residuals.
    auto p = Problem.unconstrained(CscView.diagonal([1]), [-1e40]);
    auto settings = accurate();
    settings.maxIterations = 1;
    auto solver = Solver(p, settings);
    auto result = solver.solve();
    assert(result.status == SolveStatus.nonConvex && isNaN(result.objective));
    assert(!result.x.length && !result.y.length && solver.isOpen);
    double[1] x = 42;
    auto info = solver.solveInto(x[], null);
    assert(info.status == SolveStatus.nonConvex && isNaN(info.objective));
    assert(x[0] == 42 && solver.isOpen);
}

@safe unittest
{
    // With a one-iteration budget only the exact warm start can converge.
    auto p = Problem(CscView(1, 1, [0, 1], [0], [2]), [-4],
        CscView(0, 1, [0, 0], null, null), null, null);
    auto settings = accurate();
    settings.maxIterations = 1;
    auto s = Solver(p, settings);
    s.warmStart([2]);
    assert(s.solve().status == SolveStatus.solved);
    s.coldStart();
    auto limited = s.solve();
    assert(limited.dualResidual > .1);
    assert(limited.status == SolveStatus.maxIterations);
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
