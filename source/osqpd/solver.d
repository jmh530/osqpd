/**
Solve a $(LINK2 matrix.html#Problem, quadratic program) and inspect its outcome.

Use $(LINK2 #solve, solve) for a single problem or
$(LINK2 #Solver.solve, Solver.solve) to reuse the native workspace.
Both return a `SolveResult` with independent copies of the output vectors.
Choose $(LINK2 #solveInto, solveInto) or $(LINK2 #Solver.solveInto, Solver.solveInto)
to reuse your own buffers.

The `try` variants return an $(LINK2 matrix.html#ApiStatus, ApiStatus).
Check `ok` first, then read the $(LINK2 #SolveStatus, solve status).
A successful call can report infeasibility.
*/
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

// ImportC omits valueless macros. Check the generated CMake directive once.
private enum bool profilingEnabled = () {
    import std.string : splitLines, strip;
    foreach (line; import("osqp_configure.h").splitLines)
        if (line.strip == "#define OSQP_ENABLE_PROFILING") return true;
    return false;
}();

/**
Start with `Settings settings;` for a new solver. To change an open solver,
edit a copy of $(LINK2 #Solver.settings, Solver.settings) and pass it to
$(LINK2 #Solver.updateSettings, Solver.updateSettings). Only `scaling`
requires a new setup.

The defaults below apply to OSQP 1.0.0 with the built-in CPU backend.
*/
struct Settings
{
    /// Whether the installed OSQP 1.0.0 build can enforce a time limit.
    enum bool supportsTimeLimit = profilingEnabled;

    /// Print progress reports by default. OSQP may still print diagnostics when this is false.
    bool verbose = c.OSQP_VERBOSE != 0;
    /// Try to refine an optimal solution. Off by default. Polishing can allocate native memory.
    bool polishing = c.OSQP_POLISHING != 0;
    /// Reuse the previous iterates on subsequent solves. Enabled by default.
    /// After primal or dual infeasibility, OSQP resets both iterates to zero
    /// without changing this setting.
    bool warmStarting = c.OSQP_WARM_STARTING != 0;
    /// Number of scaling passes at setup. Defaults to 10. Set to zero to disable scaling.
    Index scaling = c.OSQP_SCALING;
    /// Iteration budget per solve. Defaults to 4000 and must be positive and below `Index.max`.
    Index maxIterations = c.OSQP_MAX_ITER;
    /// Absolute convergence tolerance. Defaults to 0.001. Both tolerances must be finite and nonnegative.
    double epsAbs = c.OSQP_EPS_ABS;
    /// Relative convergence tolerance. Defaults to 0.001. At least one tolerance must be positive.
    double epsRel = c.OSQP_EPS_REL;
    /// Positive finite seconds, including setup on the first run and updates on later runs.
    /// Without profiling, only the native default of 1e10 seconds is accepted.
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

    private void applyTo(ref c.OSQPSettings result) const @safe nothrow @nogc
    {
        result.verbose = verbose;
        result.polishing = polishing;
        result.warm_starting = warmStarting;
        result.scaling = scaling;
        result.max_iter = maxIterations;
        result.eps_abs = epsAbs;
        result.eps_rel = epsRel;
        result.time_limit = timeLimit;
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

/**
Why OSQP stopped. An inaccurate status means that OSQP met the corresponding
test with tolerances relaxed by a factor of ten. Decide whether that accuracy
is sufficient before using the result.
*/
enum SolveStatus : Index
{
    /// No outcome is available. This is the initial state of `SolveInfo`.
    unsolved = c.OSQP_UNSOLVED,
    /// The iterate meets the requested convergence criteria.
    solved = c.OSQP_SOLVED,
    /// The iterate meets the relaxed convergence criteria.
    solvedInaccurate = c.OSQP_SOLVED_INACCURATE,
    /// The constraints have no common feasible point. Inspect the primal certificate.
    primalInfeasible = c.OSQP_PRIMAL_INFEASIBLE,
    /// The primal infeasibility certificate meets the relaxed test.
    primalInfeasibleInaccurate = c.OSQP_PRIMAL_INFEASIBLE_INACCURATE,
    /// The dual is infeasible. The dual certificate gives a direction of descent.
    dualInfeasible = c.OSQP_DUAL_INFEASIBLE,
    /// The dual infeasibility certificate meets the relaxed test.
    dualInfeasibleInaccurate = c.OSQP_DUAL_INFEASIBLE_INACCURATE,
    /// OSQP exhausted the iteration budget. The last iterate may be infeasible.
    maxIterations = c.OSQP_MAX_ITER_REACHED,
    /// OSQP exhausted the time budget. The last iterate may be infeasible.
    timeLimit = c.OSQP_TIME_LIMIT_REACHED,
    /// Residuals diverged. Check convexity and scaling. No solution vectors are available.
    nonConvex = c.OSQP_NON_CVX,
    /// Native status. OSQP 1.0.0 returns an API error on interruption.
    interrupted = c.OSQP_SIGINT
}

/// Outcome of the optional refinement step, reported separately from `SolveStatus`.
enum PolishStatus : Index
{
    /// Polishing was disabled or skipped for this outcome.
    notPerformed = c.OSQP_POLISH_NOT_PERFORMED,
    /// OSQP accepted the refined solution.
    success = c.OSQP_POLISH_SUCCESS,
    /// Refinement did not improve the result enough to replace the original iterate.
    failed = c.OSQP_POLISH_FAILED,
    /// OSQP could not solve the polishing system. A native call failure takes the API error path.
    linearSystemError = c.OSQP_POLISH_LINSYS_ERROR,
    /// No constraints appeared active at the solution, so refinement was unnecessary.
    noActiveSet = c.OSQP_POLISH_NO_ACTIVE_SET_FOUND
}

/**
Scalar diagnostics for one solve, independent of solver lifetime.

If OSQP 1.0.0 times out just after a termination check, it can return
new iterates with older diagnostics. In this case both residuals,
`rhoEstimate` and the objectives and gap for the iterate are `double.nan`.
The native status can be `timeLimit` or an inaccurate outcome.

Times are native OSQP measurements in seconds. All five are `double.nan`
when profiling is disabled or no solve has completed. A measured phase
can take zero seconds at the clock's resolution.
*/
struct SolveInfo
{
    /// Reason the solve ended. Check this before using any vector or the objective.
    SolveStatus status;
    /// Result of refinement for this solve, if attempted.
    PolishStatus polishing;
    /// Native count. A time limit can stop on the first step and report zero.
    Index iterations;
    /// Objective at the returned iterate. OSQP reports `infinity` for primal
    /// infeasibility and `-infinity` for dual infeasibility. Nonconvex termination yields NaN.
    double objective;
    /// Infinity norm of the primal residual Ax minus OSQP's auxiliary variable z.
    double primalResidual;
    /// Infinity norm of the stationarity residual `P x + q + A' y`.
    double dualResidual;
    /// Dual objective at the returned iterate, or `double.nan` without an iterate.
    double dualObjective;
    /// Signed primal objective minus dual objective, or `double.nan` without an iterate.
    double dualityGap;
    /// Number of changes OSQP made to the ADMM penalty parameter rho during this solve.
    Index rhoUpdates;
    /// Estimate of rho from the final residuals before polishing. The solver may use a different rho.
    double rhoEstimate;

    /// Whether the installed OSQP build records native timings.
    enum bool supportsTiming = profilingEnabled;
    /// Original workspace setup time, retained across solves.
    double setupTime;
    /// Time spent solving, excluding setup, updates and polishing.
    double solveTime;
    /// Time OSQP spent updating problem data since setup or the previous solve.
    /// This can include the wrapper's empty update to clear the previous status.
    double updateTime;
    /// Time OSQP recorded for refinement. Zero when profiling is enabled and polishing was skipped.
    double polishTime;
    /// Solve and polish time plus setup time on the first solve or update time on later solves.
    double runTime;

    /// Whether the output contains a primal infeasibility certificate, including an inaccurate one.
    bool hasPrimalCertificate() const @safe pure nothrow @nogc
    {
        return status == SolveStatus.primalInfeasible ||
            status == SolveStatus.primalInfeasibleInaccurate;
    }

    /// Whether the output contains a dual infeasibility certificate, including an inaccurate one.
    bool hasDualCertificate() const @safe pure nothrow @nogc
    {
        return status == SolveStatus.dualInfeasible ||
            status == SolveStatus.dualInfeasibleInaccurate;
    }

    /// True for both solved statuses and for time or iteration limits.
    /// A limit can leave an infeasible iterate or unavailable diagnostics.
    bool hasIterate() const @safe pure nothrow @nogc
    {
        return status == SolveStatus.solved || status == SolveStatus.solvedInaccurate ||
            status == SolveStatus.maxIterations || status == SolveStatus.timeLimit;
    }
}

/**
A snapshot of one solve. Its GC-owned arrays survive later solves, updates
and workspace destruction. Copying the struct shares those arrays. Use
`.dup` on a slice if you need a separate mutable copy.

Only the vectors associated with the current status are populated.
For an optimum or a limit, inspect `x` and `y`. For infeasibility, use
`hasPrimalCertificate` or `hasDualCertificate` to find the available
certificate. Nonconvex termination leaves all four slices empty.
*/
struct SolveResult
{
    /// Diagnostics. The alias also lets you write `result.status` or `result.hasIterate`.
    SolveInfo info;
    alias info this;
    /// Primal iterate, one value per variable when `hasIterate` is true.
    double[] x;
    /// Dual iterate, one multiplier per constraint row. Empty for unconstrained problems.
    double[] y;
    /// Evidence of incompatible constraints, one entry per row when `hasPrimalCertificate` is true.
    double[] primalCertificate;
    /// Descent direction, one entry per variable when `hasDualCertificate` is true.
    double[] dualCertificate;
}

/**
Solve one problem and release the native workspace before returning.

Params:
    problem = Borrowed matrices, linear cost and bounds.
    settings = Options for this solve. Omit to use native defaults.
Returns: A snapshot with diagnostics and any applicable vectors.
Throws: `OsqpException` if validation, setup or the native solve fails.
*/
SolveResult solve(scope const Problem problem, Settings settings = Settings.init) @safe
{
    auto solver = Solver(problem, settings);
    return solver.solve();
}

/**
Solve once without throwing. The output vectors use the D garbage collector.

Params:
    problem = Problem data borrowed for this call.
    result = Owned snapshot on success, reset to `SolveResult.init` on failure.
    settings = Options for this solve.
Returns: The API status. When `ok` is true, inspect `result.status`.
*/
ApiStatus trySolve(scope const Problem problem, out SolveResult result,
    Settings settings = Settings.init) @safe nothrow
{
    Solver solver;
    auto status = solver.trySetup(problem, settings);
    if (!status.ok) return status;
    return solver.trySolve(result);
}

/**
Solve once into two nonoverlapping slices. An iterate fills both buffers.
Primal infeasibility writes a certificate only to `y`, dual infeasibility
only to `x`. Nonconvex termination leaves both buffers untouched.

Params:
    problem = Problem data borrowed for this call.
    x = Output buffer of length `problem.q.length`.
    y = Output buffer of length `problem.lower.length`. Use null for zero constraints.
    settings = Options for this solve.
Returns: Diagnostics for the current solve.
Throws: `OsqpException` on invalid input, setup failure or native solve failure.
*/
SolveInfo solveInto(scope const Problem problem, scope double[] x, scope double[] y,
    Settings settings = Settings.init) @safe
{
    SolveInfo info;
    trySolveInto(problem, x, y, info, settings).check();
    return info;
}

/**
Solve once using caller storage without exceptions or D GC allocation.
OSQP still allocates and releases a native workspace on every call.

Params:
    problem = Problem data borrowed for this call.
    x = Primal iterate or dual infeasibility certificate, one entry per variable.
    y = Dual iterate or primal infeasibility certificate, one entry per constraint.
        This buffer must not overlap x.
    info = Diagnostics on success, reset to `SolveInfo.init` on failure.
    settings = Options for this solve.
Returns: The API status. Failure leaves both buffers untouched. On success
    follow the output rules of $(LINK2 #Solver.solveInto, Solver.solveInto).
*/
ApiStatus trySolveInto(scope const Problem problem, scope double[] x, scope double[] y,
    out SolveInfo info, Settings settings = Settings.init) @safe nothrow @nogc
{
    Solver solver;
    auto status = solver.trySetup(problem, settings);
    if (!status.ok) return status;
    return solver.trySolveInto(x, y, info);
}

/**
Own one native OSQP workspace and reuse it across solves.

Construct a solver with a problem or call `trySetup` on a closed solver.
A local variable releases its workspace on scope exit. You can also call
`close` explicitly. Transfer ownership with `std.algorithm.mutation.move`.
The source is closed after the move.

Use $(LINK2 #_Solver.updateVectors, updateVectors) to change the linear
cost and bounds together. For a fixed sparsity pattern, use
$(LINK2 #_Solver.updateP, updateP) or $(LINK2 #_Solver.updateA, updateA)
to replace one matrix's stored values or selected entries. Use
$(LINK2 #_Solver.updateMatrices, updateMatrices) when both matrices change.
Use $(LINK2 #_Solver.updateSettings, updateSettings) to adjust tolerances
or limits between solves. Changing dimensions, sparsity or scaling requires
a new setup.

Updates and warm starts copy their inputs during the call. Validation errors
leave an open workspace usable. If a native data update or solve fails,
the solver closes because its factorization may have changed. Call
`trySetup` with the desired problem to start over.

Serialize access to each solver. If OSQP installs an interrupt handler,
serialize solves across all instances in the process.
*/
struct Solver
{
    /// Copying is disabled because the workspace has a single owner.
    @disable this(this);
    private c.OSQPSolver* handle;
    private size_t n, m;
    private size_t pCount, aCount;

    /**
    Validate the problem and create the native workspace.

    Params:
        problem = Matrices, cost and bounds. OSQP copies them during setup.
        settings = Options for this workspace. Omit to use native defaults.
    Throws: `OsqpException` on invalid input, version mismatch or native setup failure.
    */
    this(scope const Problem problem, Settings settings = Settings.init) @safe
    {
        trySetup(problem, settings).check();
    }

    /// True when this solver owns a workspace and can accept updates or solve calls.
    bool isOpen() const @safe nothrow @nogc { return handle !is null; }

    /// Required length of the primal buffer, or zero when closed.
    size_t variableCount() const @safe pure nothrow @nogc { return n; }

    /// Required length of the dual buffer, or zero when closed.
    size_t constraintCount() const @safe pure nothrow @nogc { return m; }

    /**
    Initialize a default-constructed, closed or moved-from solver. OSQP
    allocates native memory and copies the input during this call.

    Params:
        problem = Borrowed data for the new workspace.
        settings = Options for the new workspace.
    Returns: Success if ready to solve. Calling this on an open solver
        returns an error and preserves the existing workspace. A failed
        setup on a closed solver leaves it closed.
    */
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

        c.OSQPSettings config;
        native!(c.osqp_set_default_settings)(&config);
        settings.applyTo(config);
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

    /**
    Return a read-only snapshot of the current settings, including any change
    to warm starting made by `warmStart`. Use `Settings next = solver.settings;`
    for an editable copy and call `updateSettings(next)` to apply it.

    Throws: `OsqpException` if the solver is closed.
    */
    @property const(Settings) settings() const @safe
    {
        Settings result;
        tryGetSettings(result).check();
        return result;
    }

    /// Copy the current settings into `result`. A closed solver returns an
    /// API error and resets `result` to `Settings.init`.
    ApiStatus tryGetSettings(out Settings result) const @safe nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        const config = handle.settings;
        result.verbose = config.verbose != 0;
        result.polishing = config.polishing != 0;
        result.warmStarting = config.warm_starting != 0;
        result.scaling = config.scaling;
        result.maxIterations = config.max_iter;
        result.epsAbs = config.eps_abs;
        result.epsRel = config.eps_rel;
        result.timeLimit = config.time_limit;
        return ApiStatus.init;
    }

    /**
    Replace the exposed settings without rebuilding the workspace.
    Start with `Settings next = solver.settings;` to keep unchanged options.
    The problem data and current iterates are preserved.

    Params:
        next = Complete settings with the same scaling as at setup.
    Throws: `OsqpException` for a closed solver or rejected settings.
        Rejection leaves an open solver and its settings unchanged.
    */
    void updateSettings(Settings next) @safe
    {
        tryUpdateSettings(next).check();
    }

    /// Apply the same changes as `updateSettings` and return the API status.
    /// An error leaves the workspace and its settings unchanged.
    ApiStatus tryUpdateSettings(Settings next) @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (next.scaling != handle.settings.scaling)
            return ApiStatus("Changing scaling requires a new setup");
        auto status = next.validate();
        if (!status.ok) return status;

        // Preserve native options outside the D interface. OSQP 1.0.0
        // validates this copy before writing any settings to the workspace.
        auto config = *handle.settings;
        next.applyTo(config);
        auto code = native!(c.osqp_update_settings)(handle, &config);
        if (code) return ApiStatus("OSQP rejected the settings", code);
        return ApiStatus.init;
    }

    /**
    Replace the linear cost without rebuilding the workspace.

    Params:
        q = One finite coefficient per variable.
    Throws: `OsqpException` for a closed solver, invalid cost or failed native update.
    */
    void updateCost(scope const(double)[] q) @safe
    {
        tryUpdateCost(q).check();
    }

    /// Replace all `variableCount` finite entries of the linear cost and return the API status.
    /// A native update error closes the solver.
    ApiStatus tryUpdateCost(scope const(double)[] q) @trusted nothrow @nogc
    {
        auto status = checkCost(q);
        if (!status.ok) return status;
        return updated(native!(c.osqp_update_data_vec)(handle, q.ptr, null, null));
    }

    private ApiStatus checkCost(scope const(double)[] q) const @safe nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (q.length != n || !finite(q)) return ApiStatus("Invalid linear cost");
        return ApiStatus.init;
    }

    /**
    Replace the bounds of every constraint. To change one side, pass the
    current values of the other side again. Each lower bound must be at
    most its upper bound.

    Params:
        lower = One value per row. Use `-infinity` for a missing lower bound.
        upper = One value per row. Use `infinity` for a missing upper bound.
    Throws: `OsqpException` for a closed solver, invalid bounds or failed native update.
    */
    void updateBounds(scope const(double)[] lower, scope const(double)[] upper) @safe
    {
        tryUpdateBounds(lower, upper).check();
    }

    /// Apply the same checks as `updateBounds` and return the API status.
    /// Both slices must have length `constraintCount`. A native update error closes the solver.
    ApiStatus tryUpdateBounds(scope const(double)[] lower, scope const(double)[] upper)
        @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        auto status = checkBounds(lower, upper, m);
        if (!status.ok || !m) return status;
        return updated(native!(c.osqp_update_data_vec)(handle, null, lower.ptr, upper.ptr));
    }

    /**
    Replace the linear cost and both bounds in one OSQP call.

    The solver checks all three vectors before changing the workspace.
    Each lower bound must be at most its upper bound. For an unconstrained
    problem, pass `null` for both bounds or use `updateCost` instead.

    Params:
        q = One finite coefficient per variable.
        lower = One value per row. Use `-infinity` for a missing lower bound.
        upper = One value per row. Use `infinity` for a missing upper bound.
    Throws: `OsqpException` for a closed solver, invalid input or failed native update.
        A native update failure closes the solver.
    */
    void updateVectors(scope const(double)[] q, scope const(double)[] lower,
        scope const(double)[] upper) @safe
    {
        tryUpdateVectors(q, lower, upper).check();
    }

    /// Replace the cost and bounds as in `updateVectors` and return the API status.
    /// Validation errors leave all three vectors unchanged. A native update error
    /// closes the solver.
    ApiStatus tryUpdateVectors(scope const(double)[] q, scope const(double)[] lower,
        scope const(double)[] upper) @trusted nothrow @nogc
    {
        auto status = checkCost(q);
        if (!status.ok) return status;
        status = checkBounds(lower, upper, m);
        if (!status.ok) return status;
        return updated(native!(c.osqp_update_data_vec)(handle, q.ptr,
            m ? lower.ptr : null, m ? upper.ptr : null));
    }

    /**
    Update the quadratic cost matrix P and keep the current A.

    Pass just `pValues` to replace all stored upper-triangle entries in the original
    CSC order. To change selected entries, pass their positions in
    `problem.P.values` as the second argument. For example,
    `updateP([4, 2], [0, 2])` changes the first and third stored entries.
    P must remain positive semidefinite. Changing a stored value to zero
    preserves its position. A failed native update closes the solver.

    Params:
        pValues = One finite value per position, or per stored entry if positions are omitted.
        positions = Strictly increasing, zero-based offsets into the original value array.
            Two empty slices leave an open solver unchanged.
    Throws: `OsqpException` for a closed solver, invalid input or failed refactorization.
    */
    void updateP(scope const(double)[] pValues) @safe
    {
        tryUpdateP(pValues).check();
    }

    /// ditto
    void updateP(scope const(double)[] pValues, scope const(Index)[] positions) @safe
    {
        tryUpdateP(pValues, positions).check();
    }

    /// Update all or selected entries of P as in `updateP` and return the API status.
    /// Validation errors leave the workspace unchanged. Native failure closes the solver.
    ApiStatus tryUpdateP(scope const(double)[] pValues) @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (pValues.length != pCount || !finite(pValues))
            return ApiStatus("Expected finite values for the original P pattern");
        if (!pCount) return ApiStatus.init;
        return replaceMatrices(pValues, null);
    }

    /// ditto
    ApiStatus tryUpdateP(scope const(double)[] pValues, scope const(Index)[] positions)
        @safe nothrow @nogc
    {
        return tryUpdateMatrices(pValues, positions, null, null);
    }

    /**
    Update the constraint matrix A and keep the current P.

    Pass just `aValues` to replace all stored entries in the original CSC order.
    To change selected entries, pass their positions in `problem.A.values`
    as the second argument. For example, `updateA([1.5], [1])` changes
    the second stored entry. A failed native update closes the solver.

    Params:
        aValues = One finite value per position, or per stored entry if positions are omitted.
        positions = Strictly increasing, zero-based offsets into the original value array.
            Two empty slices leave an open solver unchanged.
    Throws: `OsqpException` for a closed solver, invalid input or failed refactorization.
    */
    void updateA(scope const(double)[] aValues) @safe
    {
        tryUpdateA(aValues).check();
    }

    /// ditto
    void updateA(scope const(double)[] aValues, scope const(Index)[] positions) @safe
    {
        tryUpdateA(aValues, positions).check();
    }

    /// Update all or selected entries of A as in `updateA` and return the API status.
    /// Validation errors leave the workspace unchanged. Native failure closes the solver.
    ApiStatus tryUpdateA(scope const(double)[] aValues) @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (aValues.length != aCount || !finite(aValues))
            return ApiStatus("Expected finite values for the original A pattern");
        if (!aCount) return ApiStatus.init;
        return replaceMatrices(null, aValues);
    }

    /// ditto
    ApiStatus tryUpdateA(scope const(double)[] aValues, scope const(Index)[] positions)
        @safe nothrow @nogc
    {
        return tryUpdateMatrices(null, null, aValues, positions);
    }

    private static ApiStatus checkEntries(string matrix)(scope const(double)[] values,
        scope const(Index)[] positions, size_t count) @safe nothrow @nogc
    {
        if (values.length != positions.length)
            return ApiStatus(matrix ~ " needs one value per position");
        // OSQP checks the count but uses each position directly as an array index.
        Index previous = -1;
        foreach (i, position; positions)
        {
            if (position <= previous || position >= count)
                return ApiStatus(matrix ~ " positions must be strictly increasing and in range");
            if (!isFinite(values[i])) return ApiStatus(matrix ~ " values must be finite");
            previous = position;
        }
        return ApiStatus.init;
    }

    /**
    Update P and A in one refactorization, keeping their original CSC patterns.

    Pass two value arrays to replace all stored entries. To change selected
    entries, follow each value array with its positions. For example,
    `updateMatrices([4], [0], [1, 1], [0, 2])` changes the first stored
    entry of P and the first and third entries of A. Supply two empty
    slices for a matrix to leave it unchanged. Four empty slices skip
    the native call on an open solver.

    Both updates are validated before either matrix changes. P must remain
    positive semidefinite. A stored entry may become zero or vice versa.
    Adding or removing an entry requires a new setup.

    Params:
        pValues = One finite value per position in the upper triangle of P,
            or per stored entry if positions are omitted.
        pPositions = Strictly increasing, zero-based offsets into `problem.P.values`.
        aValues = One finite value per position in A, or per stored entry if positions are omitted.
        aPositions = Strictly increasing, zero-based offsets into `problem.A.values`.
    Throws: `OsqpException` for a closed solver, invalid input or failed refactorization.
    */
    void updateMatrices(scope const(double)[] pValues, scope const(double)[] aValues) @safe
    {
        tryUpdateMatrices(pValues, aValues).check();
    }

    /// ditto
    void updateMatrices(scope const(double)[] pValues, scope const(Index)[] pPositions,
        scope const(double)[] aValues, scope const(Index)[] aPositions) @safe
    {
        tryUpdateMatrices(pValues, pPositions, aValues, aPositions).check();
    }

    /// Update all or selected entries as in `updateMatrices` and return the API status.
    /// Validation errors leave both matrices unchanged. Native failure closes the solver.
    ApiStatus tryUpdateMatrices(scope const(double)[] pValues, scope const(double)[] aValues)
        @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        if (pValues.length != pCount || !finite(pValues))
            return ApiStatus("Expected finite values for the original P pattern");
        if (aValues.length != aCount || !finite(aValues))
            return ApiStatus("Expected finite values for the original A pattern");
        return replaceMatrices(pValues, aValues);
    }

    /// ditto
    ApiStatus tryUpdateMatrices(scope const(double)[] pValues, scope const(Index)[] pPositions,
        scope const(double)[] aValues, scope const(Index)[] aPositions) @trusted nothrow @nogc
    {
        if (!isOpen) return ApiStatus("Solver is closed");
        auto status = checkEntries!"P"(pValues, pPositions, pCount);
        if (!status.ok) return status;
        status = checkEntries!"A"(aValues, aPositions, aCount);
        if (!status.ok || (!pValues.length && !aValues.length)) return status;
        return replaceMatrices(pValues, aValues, pPositions, aPositions);
    }

    // Full replacements match the original count. Indexed replacements
    // have distinct in-range positions, so their counts also fit Index.
    // OSQP 1.0.0 needs a null value pointer to skip a matrix, even at count zero.
    private ApiStatus replaceMatrices(scope const(double)[] pValues, scope const(double)[] aValues,
        scope const(Index)[] pPositions = null, scope const(Index)[] aPositions = null)
        @system nothrow @nogc
    {
        return updated(native!(c.osqp_update_data_mat)(handle,
            pValues.length ? pValues.ptr : null, pPositions.length ? pPositions.ptr : null,
            cast(Index) pValues.length,
            aValues.length ? aValues.ptr : null, aPositions.length ? aPositions.ptr : null,
            cast(Index) aValues.length));
    }

    // A failed native refactorization may have already modified the workspace.
    private ApiStatus updated(Index code) @safe nothrow @nogc
    {
        if (!code) return ApiStatus.init;
        close();
        return ApiStatus("OSQP update failed and the workspace was closed", code);
    }

    /**
    Set one or both starting iterates and enable warm starting. An empty
    slice keeps the corresponding iterate. Pass `warmStart(null, y)` to
    supply only the dual iterate.

    Params:
        x = One finite value per variable, or an empty slice.
        y = One finite value per constraint, or an empty slice.
    Throws: `OsqpException` for a closed solver, two empty inputs, an invalid
        iterate or a failed native call.
    */
    void warmStart(scope const(double)[] x, scope const(double)[] y = null) @safe
    {
        tryWarmStart(x, y).check();
    }

    /// Set the starting iterates as in `warmStart` and return the API status.
    /// Supply at least one nonempty slice. Both slices may be reused immediately.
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

    /// Reset the iterates to zero while preserving the problem and warm-start setting.
    /// Throws: `OsqpException` if the solver is closed.
    void coldStart() @safe
    {
        tryColdStart().check();
    }

    /// Zero the iterates as in `coldStart`. Return an API error if closed.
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
        if (info.status == SolveStatus.solved && handle.settings.polishing != 0)
            info.polishing = cast(PolishStatus) data.status_polish;
        info.iterations = data.iter;
        info.rhoUpdates = data.rho_updates;
        static if (SolveInfo.supportsTiming)
        {
            info.setupTime = data.setup_time;
            info.solveTime = data.solve_time;
            info.updateTime = data.update_time;
            info.polishTime = data.polish_time;
            info.runTime = data.run_time;
            if (staleAfterTimeout(info.status, data.iter, *handle.settings))
            {
                // Infeasibility sentinels depend only on status. Leave the
                // iterate-dependent fields at their default NaNs.
                if (info.hasPrimalCertificate || info.hasDualCertificate)
                    info.objective = data.obj_val;
                return ApiStatus.init;
            }
        }
        // OSQP 1.0.0 casts the integer 0x7fc00000 to a finite OSQPFloat.
        info.objective = info.status == SolveStatus.nonConvex ? double.nan : data.obj_val;
        info.primalResidual = data.prim_res;
        info.dualResidual = data.dual_res;
        // OSQP leaves intermediate objective diagnostics in place for certificates.
        // Keep the default NaNs whenever there is no corresponding iterate.
        if (info.hasIterate)
        {
            info.dualObjective = data.dual_obj_val;
            info.dualityGap = data.duality_gap;
        }
        info.rhoEstimate = data.rho_estimate;
        return ApiStatus.init;
    }

    // OSQP 1.0.0 checks the clock after advancing x and y but before
    // refreshing the termination flag. If the preceding step was a check,
    // it skips update_info and reports that step's count and cached P*x.
    // The relaxed test can replace the timeout with an inaccurate status.
    // At max_iter the same status comes from an ordinary iteration limit.
    private static bool staleAfterTimeout(SolveStatus status, Index iterations,
        ref const c.OSQPSettings settings) @safe pure nothrow @nogc
    {
        const earlyInaccurate = iterations < settings.max_iter &&
            (status == SolveStatus.solvedInaccurate ||
             status == SolveStatus.primalInfeasibleInaccurate ||
             status == SolveStatus.dualInfeasibleInaccurate);
        return (status == SolveStatus.timeLimit || earlyInaccurate) &&
            iterations > 0 && settings.check_termination > 0 &&
            iterations % settings.check_termination == 0;
    }

    /**
    Solve the current problem and copy its output into GC-owned arrays.

    Returns: A snapshot that remains valid after updates, later solves and cleanup.
    Throws: `OsqpException` if the solver is closed or the native solve fails.
    */
    SolveResult solve() @safe
    {
        SolveResult result;
        trySolve(result).check();
        return result;
    }

    /// Write a GC-owned snapshot to `result` and return the API status.
    /// On failure `result` is reset to `SolveResult.init`. On success check
    /// `result.status` to distinguish an optimum from a limit or infeasibility.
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

    /**
    Solve into two nonoverlapping buffers. No D GC allocation is needed
    on success. OSQP can still allocate native memory.

    If `hasIterate` is true, both buffers receive the last iterate. For
    primal infeasibility only `y` receives a certificate. For dual
    infeasibility only `x` receives a certificate. Nonconvex termination
    leaves both buffers untouched. Always check the returned status before
    reading reused buffers. On API failure both buffers keep their values.

    Params:
        x = Exactly `variableCount` doubles.
        y = Exactly `constraintCount` doubles. Use null for zero constraints.
    Returns: Diagnostics for this solve.
    Throws: `OsqpException` for a closed solver, invalid buffers or a failed native solve.
    */
    SolveInfo solveInto(scope double[] x, scope double[] y) @safe
    {
        SolveInfo info;
        trySolveInto(x, y, info).check();
        return info;
    }

    /**
    Solve into caller storage without exceptions or D GC allocation.

    Params:
        x = Buffer of length `variableCount`.
        y = Buffer of length `constraintCount` that does not overlap x.
        info = Diagnostics on success, reset to `SolveInfo.init` on failure.
    Returns: The API status. Failure leaves both buffers untouched. On success
        use `info.status` and the output rules of $(LINK2 #Solver.solveInto, solveInto).
    */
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

    /// Release native storage and reset both counts to zero. Repeated calls are safe.
    /// Previously returned snapshots and caller buffers keep their values.
    void close() scope @trusted nothrow @nogc
    {
        if (handle) native!(c.osqp_cleanup)(handle);
        handle = null;
        n = m = pCount = aCount = 0;
    }

    /// Release any workspace still owned at scope exit.
    ~this() scope @safe nothrow @nogc { close(); }
}

/// Solve twice with the same workspace and keep the first solution.
@safe unittest
{
    import std.math : abs;
    auto p = Problem.unconstrained(CscView.diagonal([2]), [-4]);
    Settings settings;
    settings.verbose = false;
    auto solver = Solver(p, settings);
    auto first = solver.solve();
    solver.updateCost([-6]);
    auto second = solver.solve();
    solver.close();
    assert(first.status == SolveStatus.solved && abs(first.x[0] - 2) < 0.001);
    assert(second.status == SolveStatus.solved && abs(second.x[0] - 3) < 0.001);
}

@safe unittest
{
    // Simulate osqp_solve exiting before it refreshes an earlier solution.
    import std.math : isNaN;
    static Index failedSolve(c.OSQPSolver*) @safe nothrow @nogc { return 1; }
    auto p = exampleProblem();
    auto solver = Solver(p, accurate());
    auto info = solver.solve().info;
    assert(info.status == SolveStatus.solved);
    auto failure = solver.run!failedSolve(info);
    assert(!failure.ok && failure.nativeCode == 1 && !solver.isOpen);
    assert(info.status == SolveStatus.unsolved);
    assert(isNaN(info.dualObjective) && isNaN(info.dualityGap));
    assert(info.rhoUpdates == 0 && isNaN(info.rhoEstimate) && isNaN(info.runTime));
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
    assert(abs(result.dualObjective - 1.88) < 1e-6 && abs(result.dualityGap) < 1e-6);
    assert(result.primalResidual < 1e-6 && result.dualResidual < 1e-6);
    assert(result.polishing == PolishStatus.notPerformed);
    assert(!result.primalCertificate.length && !result.dualCertificate.length);
    settings.maxIterations = 1;
    assert(trySolve(p, result, settings).ok);
    assert(result.status == SolveStatus.maxIterations && result.x.length == 2);
    // The first iterate is infeasible and the native gap is signed.
    assert(result.dualityGap < 0);
    assert(abs(result.objective - result.dualObjective - result.dualityGap) < 1e-10);
    assert(!trySolve(Problem.init, result).ok && !result.x.length);
}

@safe unittest
{
    import std.math : abs, isNaN;
    auto settings = accurate();
    settings.polishing = true;
    auto solver = Solver(exampleProblem(), settings);
    double[2] x;
    double[3] y;

    // Check the snapshots against the same native solve. Never compare
    // clock readings across workspaces or require a nonzero duration.
    void check(ref const SolveInfo info, bool first) @safe
    {
        const data = solver.handle.info;
        assert(info.rhoUpdates == data.rho_updates && info.rhoEstimate == data.rho_estimate);
        assert(info.rhoEstimate > 0 && isFinite(info.rhoEstimate));
        static if (SolveInfo.supportsTiming)
        {
            assert(info.setupTime == data.setup_time && info.solveTime == data.solve_time);
            assert(info.updateTime == data.update_time && info.polishTime == data.polish_time);
            assert(info.runTime == data.run_time);
            const overhead = first ? info.setupTime : info.updateTime;
            assert(abs(info.runTime - (overhead + info.solveTime + info.polishTime)) < 1e-12);
        }
        else
        {
            assert(isNaN(info.setupTime) && isNaN(info.solveTime) && isNaN(info.updateTime));
            assert(isNaN(info.polishTime) && isNaN(info.runTime));
        }
    }

    auto first = solver.solve();
    check(first.info, true);
    assert(first.polishing == PolishStatus.success && first.rhoUpdates > 0);
    assert(first.dualObjective == solver.handle.info.dual_obj_val);
    assert(first.dualityGap == solver.handle.info.duality_gap);

    settings.polishing = false;
    solver.updateSettings(settings);
    auto second = solver.solveInto(x[], y[]);
    check(second, false);
    assert(second.status == SolveStatus.solved && second.rhoUpdates == 0);
    static if (SolveInfo.supportsTiming)
        assert(second.setupTime == first.setupTime && second.polishTime == 0);

    solver.updateBounds([1, .6, .6], [1, .7, .7]);
    assert(solver.trySolveInto(x[], y[], second).ok);
    check(second, false);
    assert(second.hasPrimalCertificate && isNaN(second.dualObjective) && isNaN(second.dualityGap));
    assert(!solver.trySolveInto(null, null, second).ok);
    assert(isNaN(second.setupTime) && isNaN(second.solveTime) && isNaN(second.updateTime));
    assert(isNaN(second.polishTime) && isNaN(second.runTime));
    solver.close();
    assert(abs(first.dualObjective - 1.88) < 1e-6 && abs(first.dualityGap) < 1e-6);
}

@safe unittest
{
    import std.math : abs, isNaN;
    auto p = Problem(CscView(1, 1, [0, 1], [0], [2]), [-4],
        CscView(0, 1, [0, 0], null, null), null, null);
    auto result = solve(p, accurate());
    assert(result.status == SolveStatus.solved && result.y.length == 0);
    assert(abs(result.x[0] - 2) < 1e-6 && abs(result.objective + 4) < 1e-6);
    p.P = CscView(1, 1, [0, 0], null, null);
    auto unbounded = solve(p, accurate());
    assert(unbounded.hasDualCertificate && unbounded.dualCertificate[0] > .99);
    assert(isNaN(unbounded.dualObjective) && isNaN(unbounded.dualityGap));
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

@safe unittest
{
    import std.exception : assertThrown;
    import std.math : abs;
    auto p = exampleProblem();
    auto solver = Solver(p, accurate());
    double[2] q = [0, 1];
    double[3] lower = [1.2, .6, 0], upper = [1.2, .7, .7];

    // A bad cost must not install the new bounds, or vice versa.
    assert(!solver.tryUpdateVectors(null, lower[], upper[]).ok);
    assert(!solver.tryUpdateVectors([0, double.nan], lower[], upper[]).ok);
    assert(!solver.tryUpdateVectors(q[], null, upper[]).ok);
    assert(!solver.tryUpdateVectors(q[], lower[], null).ok);
    assert(!solver.tryUpdateVectors(q[], lower[], [1.2, .7, double.infinity]).ok);
    assertThrown!OsqpException(solver.updateVectors(q[], lower[], p.upper));
    auto original = solver.solve();
    assert(original.status == SolveStatus.solved && abs(original.objective - 1.88) < 1e-6);

    solver.updateVectors(q[], lower[], upper[]);
    q[] = 0;
    lower[] = 0;
    upper[] = 0;
    auto changed = solver.solve();
    assert(changed.status == SolveStatus.solved && abs(changed.objective - 2.04) < 1e-6);
    assert(abs(changed.x[0] - .6) < 1e-6 && abs(changed.x[1] - .6) < 1e-6);
    solver.updateVectors(p.q, [1, .6, .6], p.upper);
    assert(solver.solve().hasPrimalCertificate);
    solver.updateVectors(p.q, p.lower, p.upper);
    assert(abs(solver.solve().objective - original.objective) < 1e-6);
    solver.close();
    assert(!solver.tryUpdateVectors(p.q, p.lower, p.upper).ok);
    assertThrown!OsqpException(solver.updateVectors(p.q, p.lower, p.upper));
}

@safe unittest
{
    import std.math : abs;
    auto solver = Solver(Problem.unconstrained(CscView.diagonal([2]), [-4]), accurate());
    double[1] q = [-6];
    assert(!solver.tryUpdateVectors(q[], [0], [1]).ok);
    solver.updateVectors(q[], q[0 .. 0], null);
    assert(abs(solver.solve().x[0] - 3) < 1e-6);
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
    assert(s.tryUpdateMatrices(null, [1]).message ==
        "Expected finite values for the original P pattern");
    assert(s.tryUpdateMatrices([1], [1, 2]).message ==
        "Expected finite values for the original A pattern");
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
    import std.math : abs;
    auto p = exampleProblem();
    auto s = Solver(p, accurate());
    assert(!s.tryUpdateP(null).ok && !s.tryUpdateA(null).ok);
    assert(!s.tryUpdateP(p.A.values).ok && !s.tryUpdateA(p.P.values).ok);
    assertThrown!OsqpException(s.updateP([4, double.nan, 2]));
    assertThrown!OsqpException(s.updateA([1, 1, 1, double.infinity]));
    assert(s.isOpen && abs(s.solve().objective - 1.88) < 1e-6);

    // Zero A so the constraints cannot mask the negative pivots in P.
    s.updateA([0, 0, 0, 0]);
    auto failed = s.tryUpdateP([-100, 0, -100]);
    assert(!failed.ok && failed.nativeCode != 0 && !s.isOpen);
    assert(!s.tryUpdateP(p.P.values).ok && !s.tryUpdateA(p.A.values).ok);
    assertThrown!OsqpException(s.updateP(p.P.values));
    assertThrown!OsqpException(s.updateA(p.A.values));
    assert(s.trySetup(p, accurate()).ok);
}

@safe unittest
{
    import std.exception : assertThrown;
    import std.math : abs;
    auto s = Solver(exampleProblem(), accurate());
    assert(!s.tryUpdateP([2], null).ok);
    assert(!s.tryUpdateA(null, [0]).ok);
    assert(!s.tryUpdateP([2], [-1]).ok);
    assert(!s.tryUpdateP([2], [3]).ok);
    assert(!s.tryUpdateA([2], [4]).ok);
    assert(!s.tryUpdateA([2], [Index.max]).ok);
    assert(!s.tryUpdateP([2, 3], [0, 0]).ok);
    assert(!s.tryUpdateA([2, 3], [2, 1]).ok);
    assertThrown!OsqpException(s.updateP([2, double.nan], [0, 2]));
    assertThrown!OsqpException(s.updateA([2, double.infinity], [0, 3]));

    // Empty slices may have non-null pointers. They must never trigger
    // OSQP's zero-count convention for replacing the entire array.
    double[1] values = [0];
    Index[1] positions = [0];
    s.updateP(values[0 .. 0], positions[0 .. 0]);
    s.updateA(null, null);
    assert(abs(s.solve().objective - 1.88) < 1e-6);

    s.updateP([2, 0, 2], [0, 1, 2]);
    s.updateA([2, 2], [0, 2]);
    assert(abs(s.solve().x[0] - .25) < 1e-6);
    s.updateA([0, 0, 0, 0]);
    auto failed = s.tryUpdateP([-100], [2]);
    assert(!failed.ok && failed.nativeCode != 0 && !s.isOpen);
    assert(!s.tryUpdateP(null, null).ok && !s.tryUpdateA(null, null).ok);
    assertThrown!OsqpException(s.updateA([1], [0]));
}

@safe unittest
{
    import std.exception : assertThrown, collectException;
    import std.math : abs;
    auto s = Solver(exampleProblem(), accurate());

    // A valid change to either matrix must wait for validation of the other.
    assert(s.tryUpdateMatrices([4], [2], [2], [4]).message ==
        "A positions must be strictly increasing and in range");
    assert(s.tryUpdateMatrices([4], [3], [2, 2], [0, 2]).message ==
        "P positions must be strictly increasing and in range");
    assert(s.tryUpdateMatrices([4], null, [2], [0]).message == "P needs one value per position");
    assert(s.tryUpdateMatrices([4], [2], null, [0]).message == "A needs one value per position");
    assert(!s.tryUpdateMatrices([4, 2], [2, 2], [2], [0]).ok);
    assert(!s.tryUpdateMatrices([4], [2], [2, 2], [2, 0]).ok);
    auto badA = collectException!OsqpException(s.updateMatrices([4], [2], [double.nan], [0]));
    auto badP = collectException!OsqpException(s.updateMatrices([double.infinity], [2], [2], [0]));
    assert(badA !is null && badA.msg == "A values must be finite");
    assert(badP !is null && badP.msg == "P values must be finite");
    s.updateMatrices(null, null, null, null);
    assert(abs(s.solve().objective - 1.88) < 1e-6);

    s.updateMatrices([4], [2], [2, 2], [0, 2]);
    auto result = s.solve();
    assert(result.status == SolveStatus.solved);
    assert(abs(result.x[0] - .25) < 1e-6 && abs(result.x[1] - .25) < 1e-6);

    // A zero-length slice can still point into a nonempty array.
    double[1] values = [9];
    Index[1] positions = [0];
    s.updateMatrices(values[0 .. 0], positions[0 .. 0], [1, 1], [0, 2]);
    assert(abs(s.solve().x[0] - .5) < 1e-6);
    s.updateMatrices([2], [2], values[0 .. 0], positions[0 .. 0]);
    assert(abs(s.solve().objective - 1.88) < 1e-6);

    auto failed = s.tryUpdateMatrices([-100], [2], [0, 0, 0, 0], [0, 1, 2, 3]);
    assert(!failed.ok && failed.nativeCode != 0 && !s.isOpen);
    assert(!s.tryUpdateMatrices(null, null, null, null).ok);
    assertThrown!OsqpException(s.updateMatrices([4], [2], [1], [0]));
}

@safe unittest
{
    import std.math : abs;
    auto empty = CscView.fromColumns(1, [0, 0], null, null);
    auto diagonal = CscView.diagonal([1]);
    auto linear = Solver(Problem(empty, [-1], diagonal, [0], [1]), accurate());
    assert(!linear.tryUpdateP([1]).ok);
    assert(!linear.tryUpdateP([1], [0]).ok);
    linear.updateP(null, null);
    linear.updateP(diagonal.values[0 .. 0]);
    linear.updateA([2]);
    assert(abs(linear.solve().x[0] - .5) < 1e-6);

    auto free = Solver(Problem.unconstrained(diagonal, [-1]), accurate());
    assert(!free.tryUpdateA([1]).ok);
    assert(!free.tryUpdateA([1], [0]).ok);
    free.updateA(null, null);
    free.updateA(diagonal.values[0 .. 0]);
    free.updateP([4]);
    assert(abs(free.solve().x[0] - .25) < 1e-6);
}

@safe unittest
{
    // Simulate a timeout immediately after a termination check without
    // depending on clock resolution or the speed of the test machine.
    import std.math : isNaN;
    static Index timeout(c.OSQPSolver* s) @safe nothrow @nogc
    {
        s.info.status_val = c.OSQP_TIME_LIMIT_REACHED;
        s.info.iter = 2 * s.settings.check_termination;
        s.info.obj_val = s.info.dual_obj_val = s.info.duality_gap = 1;
        s.info.prim_res = s.info.dual_res = s.info.rho_estimate = 2;
        s.info.rho_updates = 3;
        s.info.solve_time = 0.125;
        return 0;
    }

    static if (SolveInfo.supportsTiming)
    {
        auto solver = Solver(exampleProblem(), accurate());
        auto info = solver.solve().info;
        assert(solver.run!timeout(info).ok && solver.isOpen);
        assert(info.status == SolveStatus.timeLimit && info.hasIterate);
        assert(info.iterations > 0 && info.rhoUpdates == 3 && info.solveTime == 0.125);
        assert(isNaN(info.objective) && isNaN(info.dualObjective) && isNaN(info.dualityGap));
        assert(isNaN(info.primalResidual) && isNaN(info.dualResidual) && isNaN(info.rhoEstimate));
        assert(solver.solve().status == SolveStatus.solved);
    }

    c.OSQPSettings config;
    config.check_termination = 7;
    config.max_iter = 21;
    assert(!Solver.staleAfterTimeout(SolveStatus.timeLimit, 0, config));
    assert(!Solver.staleAfterTimeout(SolveStatus.timeLimit, 6, config));
    assert(Solver.staleAfterTimeout(SolveStatus.timeLimit, 7, config));
    assert(!Solver.staleAfterTimeout(SolveStatus.timeLimit, 8, config));
    assert(!Solver.staleAfterTimeout(SolveStatus.solved, 7, config));
    assert(!Solver.staleAfterTimeout(SolveStatus.maxIterations, 21, config));
    foreach (status; [SolveStatus.solvedInaccurate, SolveStatus.primalInfeasibleInaccurate,
                      SolveStatus.dualInfeasibleInaccurate])
    {
        assert(Solver.staleAfterTimeout(status, 14, config));
        assert(!Solver.staleAfterTimeout(status, 21, config));
    }
    config.check_termination = 0;
    assert(!Solver.staleAfterTimeout(SolveStatus.timeLimit, 7, config));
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
        assert(isFinite(result.dualObjective) && isFinite(result.dualityGap));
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
    assert(isNaN(result.dualObjective) && isNaN(result.dualityGap));
    assert(!result.x.length && !result.y.length && solver.isOpen);
    double[1] x = 42;
    auto info = solver.solveInto(x[], null);
    assert(info.status == SolveStatus.nonConvex && isNaN(info.objective));
    assert(x[0] == 42 && solver.isOpen);
}

@safe unittest
{
    import std.math : abs;
    auto initial = accurate();
    initial.maxIterations = 1;
    auto solver = Solver(exampleProblem(), initial);
    auto limited = solver.solve();
    assert(limited.status == SolveStatus.maxIterations);

    Settings next = solver.settings;
    assert(next == initial);
    next.maxIterations = 500;
    next.epsAbs = 1e-7;
    next.epsRel = 1e-9;
    next.polishing = true;
    assert(solver.settings == initial);
    solver.updateSettings(next);
    assert(solver.settings == next);
    auto polished = solver.solve();
    assert(polished.status == SolveStatus.solved);
    assert(polished.polishing == PolishStatus.success);
    assert(abs(polished.objective - 1.88) < 1e-6);

    // OSQP retains the last polishing status when refinement is disabled.
    next.polishing = false;
    assert(solver.tryUpdateSettings(next).ok);
    double[2] x;
    double[3] y;
    auto info = solver.solveInto(x[], y[]);
    assert(info.status == SolveStatus.solved && info.polishing == PolishStatus.notPerformed);
    assert(polished.polishing == PolishStatus.success);
    assert(limited.status == SolveStatus.maxIterations);
}

@safe unittest
{
    // Updating the iteration budget must preserve an explicit warm start.
    auto initial = accurate();
    initial.scaling = 0;
    initial.warmStarting = false;
    auto solver = Solver(Problem.unconstrained(CscView.diagonal([2]), [-4]), initial);
    solver.updateCost([-6]);
    solver.warmStart([3]);
    Settings next = solver.settings;
    assert(next.warmStarting && next.scaling == 0);
    next.maxIterations = 1;
    solver.updateSettings(next);
    assert(solver.solve().status == SolveStatus.solved);
    next.warmStarting = false;
    solver.updateSettings(next);
    assert(solver.solve().status == SolveStatus.maxIterations);
    next.verbose = true;
    solver.updateSettings(next);
    assert(solver.settings == next);
    solver.updateSettings(initial);
    assert(solver.solve().status == SolveStatus.solved);
}

@safe unittest
{
    import std.exception : assertThrown;
    auto original = accurate();
    auto s = Solver(exampleProblem(), original);
    auto bad = original;
    bad.maxIterations = 1;
    bad.scaling = 0;
    assertThrown!OsqpException(s.updateSettings(bad));
    assert(!s.tryUpdateSettings(bad).ok);
    bad.scaling = original.scaling;
    bad.epsRel = double.nan;
    assert(!s.tryUpdateSettings(bad).ok);
    bad.epsAbs = bad.epsRel = 0;
    assert(!s.tryUpdateSettings(bad).ok);
    bad = original;
    bad.maxIterations = Index.max;
    assert(!s.tryUpdateSettings(bad).ok);
    bad = original;
    bad.timeLimit = double.infinity;
    assert(!s.tryUpdateSettings(bad).ok);
    assert(s.isOpen && s.settings == original && s.solve().status == SolveStatus.solved);
    s.close();
    assertThrown!OsqpException(s.settings);
    assertThrown!OsqpException(s.updateSettings(original));
    assert(!s.tryGetSettings(bad).ok && bad == Settings.init);
    assert(!s.tryUpdateSettings(original).ok);
    assert(s.trySetup(exampleProblem(), original).ok && s.settings == original);
}

@safe unittest
{
    auto initial = accurate();
    auto solver = Solver(exampleProblem(), initial);
    auto next = initial;
    next.timeLimit = 1e-15;
    auto status = solver.tryUpdateSettings(next);
    static if (Settings.supportsTimeLimit)
    {
        assert(status.ok && solver.settings == next);
        assert(solver.solve().status == SolveStatus.timeLimit);
        solver.updateSettings(initial);
    }
    else
        assert(!status.ok && status.nativeCode == 0);
    assert(solver.settings == initial);
    assert(solver.solve().status == SolveStatus.solved);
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
