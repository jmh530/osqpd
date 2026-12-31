/**
Access the OSQP C API through the installed `osqp.h` header.

Use `import osqpd.raw;` for C names such as `OSQPInt` and `osqp_solve`.
ImportC reads the generated configuration alongside the header. Build and
run with the library from that same installation.

Raw callers are responsible for pointer lifetimes, return codes and cleanup.
For example, initialize the solver pointer to null and call `osqp_cleanup`
on any handle returned by `osqp_setup`, even if setup fails. The high-level
$(LINK2 solver.html#Solver, Solver) manages that lifetime for you.

See_Also:
    $(LINK2 https://osqp.org/docs/interfaces/C.html, OSQP C API).
*/
module osqpd.raw;

public import osqp;
