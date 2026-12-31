# Defining a problem

The [first solve](../README.md#a-first-solve) splits one unit between two
variables. Each can take at most 0.7. To see where the arrays in the program
come from, write the problem using `a` and `b` for the two entries of `x`.

```text
minimize    2a² + ab + b² + a + b
subject to  a + b = 1
            0 <= a <= 0.7
            0 <= b <= 0.7
```

## Separate the quadratic and linear costs

OSQP minimizes `0.5 x' P x + q' x`. The factor of one half means that
the diagonal entries of P are twice the coefficients of the squared terms.
The two symmetric off-diagonal entries together contribute the single
cross term `ab`. The linear terms give `q = [1, 1]`.

```text
P = [4  1]      q = [1]
    [1  2]          [1]
```

For n variables, P must be an n by n symmetric positive semidefinite matrix.
Store only its upper triangle. Supply one linear coefficient per variable,
including zeros. You need at least one variable.

## Put one constraint in each row

The bounds apply to the rows of `A x`. The first row adds the two variables.
The other two rows pick out one variable each.

| Expression | Row of A | Lower | Upper |
| --- | --- | ---: | ---: |
| a + b | `[1, 1]` | 1 | 1 |
| a | `[1, 0]` | 0 | 0.7 |
| b | `[0, 1]` | 0 | 0.7 |

For m constraints, A has m rows and n columns. Both bound arrays have
length m. Equal bounds enforce an equality. To impose only a lower
bound, set the upper bound to `infinity`. For only an upper bound, set
the lower bound to `-infinity`. Use osqpd's finite sentinels here.
All other bounds must lie strictly between these sentinels, with each
lower bound at most its upper bound. IEEE infinities and NaNs fail validation.

## Store the matrices by column

`CscView.fromColumns(rows, offsets, indices, values)` reads compressed sparse
column (CSC) data. Work from left to right, writing down the row number
and value of each stored entry from top to bottom. Count from zero.

| Matrix | Column | Positions in `values` | Row indices | Values |
| --- | ---: | --- | --- | --- |
| P | 0 | 0 | `[0]` | `[4]` |
| P | 1 | 1, 2 | `[0, 1]` | `[1, 2]` |
| A | 0 | 0, 1 | `[0, 1]` | `[1, 1]` |
| A | 1 | 2, 3 | `[0, 2]` | `[1, 1]` |

The offsets mark where each column starts, followed by the total entry
count. P's second column starts at position 1 and ends just before position
3. Its values are `[1, 2]`. A stores the full matrix, so the two coefficients
of the equality occupy positions 0 and 2.

```d
auto P = CscView.fromColumns(2, [0, 1, 3], [0, 0, 1], [4, 1, 2]);
auto A = CscView.fromColumns(3, [0, 2, 4], [0, 1, 0, 2], [1, 1, 1, 1]);
auto problem = Problem(P, [1, 1], A, [1, 0, 0], [1, .7, .7]);
problem.validate().check();
```

- Start the offsets at zero. Use equal adjacent offsets for an empty
  column. The final offset must equal both the index and value counts.
- Row indices must increase strictly within each column. Combine duplicate
  entries before building the view. In P, even an explicit zero below the
  diagonal is invalid.
- Use `Index` for offset and row arrays. It resolves to `int` or `long`
  according to your OSQP installation. The published API pages use `long`.
- Keep a zero in `values` if you plan to [change that entry later](reuse.md#change-selected-entries).
  Omitting the entry removes its position from the pattern.

You can specify the column count explicitly with
`CscView(rows, cols, offsets, indices, values)`. Both forms
[borrow the arrays](storage.md#input-lifetimes). Setup validates the
problem automatically. Call `problem.validate()` to check it earlier.
This checks the structure and bounds. You remain responsible for convexity.

## Solve without constraints

For a diagonal cost, pass the diagonal entries in order. Here the objective
is `a² + 2b² - 4a + 4b`. With no constraint rows, the dual buffer is empty.

```d
import osqpd;
import std.stdio : writeln;

void main()
{
    auto problem = Problem.unconstrained(CscView.diagonal([2, 4]), [-4, 4]);
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;
    double[2] x;
    auto info = solveInto(problem, x[], null, settings);
    if (info.status == SolveStatus.solved)
        writeln(x); // [2, -1]
    else
        writeln(info.status);
}
```

See [Storage and allocation](storage.md) for the arrays these helpers
allocate and [Results and errors](results.md) for other possible outcomes.
