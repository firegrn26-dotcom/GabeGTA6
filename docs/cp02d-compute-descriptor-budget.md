# CP-02D — aggregate memory bound for the offline compute ABI

Base: `e6de753319e2df9126ff166ffc1a1389ede0dfef`.
Experimental branch: `diag-cp02d-compute-descriptor-budget`.

Device slot f[67] (0x218) takes four independently sized pairs in a
0x48-byte offline compute pipeline descriptor. Previously each pair had a
16 MiB bound, but an otherwise syntactically valid descriptor could allocate
up to 64 MiB before `fspx()` and `accc()` assembled two further containers.
This creates an avoidable memory-amplification risk for malformed input.

The adapter now checks the **sum of pair sizes** against 32 MiB with
`checked_add` **before each allocation**. The test verifies an exact-boundary
accepted copy, total-budget rejection, overflow rejection and preservation
of the accumulated budget on failure; full Windows CI must pass before the
checkpoint can be considered completed.

This is a defensive parsing guard, **not** proof of a live GTA VI compute
shader, graphics PSO, root bindings, boot, performance or GPU compatibility.
