module app;

import osqpd.raw;
import osqpd.solver : Settings;
import core.stdc.stdio : printf;
import std.stdio : writeln;
import std.string : fromStringz;
import std.math : abs;

void main()
{
    static assert(is(OSQPFloat == double));
    static assert(is(OSQPInt == int) || is(OSQPInt == long));
    writeln("OSQPInt ", OSQPInt.sizeof, " ", OSQPInt.alignof);
    writeln("OSQPFloat ", OSQPFloat.sizeof, " ", OSQPFloat.alignof);
    writeln("profiling ", cast(int) Settings.supportsTimeLimit);
    import std.meta : AliasSeq;
    static foreach (T; AliasSeq!(OSQPCscMatrix, OSQPSettings, OSQPInfo, OSQPSolution, OSQPSolver))
        writeln(T.stringof, " ", T.sizeof, " ", T.alignof);

    field!(OSQPCscMatrix, "p");
    field!(OSQPCscMatrix, "x");
    field!(OSQPCscMatrix, "owned");
    field!(OSQPSettings, "allocate_solution");
    field!(OSQPSettings, "rho");
    field!(OSQPSettings, "eps_abs");
    field!(OSQPSettings, "polish_refine_iter");
    field!(OSQPInfo, "status_val");
    field!(OSQPInfo, "obj_val");
    field!(OSQPInfo, "dual_obj_val");
    field!(OSQPInfo, "duality_gap");
    field!(OSQPInfo, "iter");
    field!(OSQPInfo, "rho_updates");
    field!(OSQPInfo, "rho_estimate");
    field!(OSQPInfo, "setup_time");
    field!(OSQPInfo, "solve_time");
    field!(OSQPInfo, "update_time");
    field!(OSQPInfo, "polish_time");
    field!(OSQPInfo, "run_time");
    field!(OSQPInfo, "rel_kkt_error");
    field!(OSQPSolution, "prim_inf_cert");
    field!(OSQPSolver, "settings");
    field!(OSQPSolver, "info");
    printf("constants %d %d %d %d %.0e\n", OSQP_SOLVED, OSQP_PRIMAL_INFEASIBLE,
        OSQP_POLISH_FAILED, OSQP_NONCVX_ERROR, OSQP_INFTY);
    writeln("version ", fromStringz(osqp_version()));
    assert(fromStringz(osqp_version()) == "1.0.0");

    OSQPInt[3] pp = [0, 1, 3], pi = [0, 0, 1], ap = [0, 2, 4];
    OSQPInt[4] ai = [0, 1, 0, 2];
    double[3] px = [4, 1, 2], l = [1, 0, 0], u = [1, .7, .7];
    double[4] ax = 1;
    double[2] q = 1;
    OSQPCscMatrix P, A;
    OSQPCscMatrix_set_data(&P, 2, 2, 3, px.ptr, pi.ptr, pp.ptr);
    OSQPCscMatrix_set_data(&A, 3, 2, 4, ax.ptr, ai.ptr, ap.ptr);
    OSQPSettings settings;
    osqp_set_default_settings(&settings);
    settings.verbose = 0;
    settings.eps_abs = settings.eps_rel = 1e-9;
    OSQPSolver* s;
    scope(exit) osqp_cleanup(s);
    auto code = osqp_setup(&s, &P, q.ptr, &A, l.ptr, u.ptr, 3, 2, &settings);
    assert(code == 0);
    code = osqp_solve(s);
    assert(code == 0 && s.info.status_val == OSQP_SOLVED);
    auto x = s.solution.x;
    assert(abs(x[0] - .3) < 1e-7 && abs(x[1] - .7) < 1e-7);
    const info = s.info;
    assert(abs(info.obj_val - 1.88) < 1e-7 && abs(info.dual_obj_val - 1.88) < 1e-7);
    assert(abs(info.duality_gap) < 1e-7 && info.rho_updates >= 0 && info.rho_estimate > 0);
    static if (Settings.supportsTimeLimit)
    {
        assert(info.setup_time >= 0 && info.solve_time >= 0);
        assert(info.update_time == 0 && info.polish_time == 0);
        assert(info.run_time == info.setup_time + info.solve_time);
    }
    printf("solution %.8f %.8f %.8f %.8f\n", x[0], x[1], info.obj_val, info.dual_obj_val);
}

private void field(T, string name)()
{
    writeln(T.stringof, ".", name, " ", __traits(getMember, T, name).offsetof);
}
