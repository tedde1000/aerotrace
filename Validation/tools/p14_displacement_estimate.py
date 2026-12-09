#!/usr/bin/python3 -I
"""P14, section 3.3: how far a finite plate's skin friction lies above Blasius over the judged window (an estimate).

Written by the specification's physics reviewer (2026-12-09), kept as written apart from this geometry's numbers and
the labels. Lengths are in units of the plate length L_p (3 m), so Re is Re_{L_p} = 3e5 (1e5 per metre) and the window
x = 0.1-0.8 m is x/L_p = 0.033-0.267.

Model: thin-airfoil theory on the displacement body. delta* = 1.7208 x/sqrt(Re_x) on the plate; the semi-infinite
sqrt(x) body induces no velocity on the plate, so only the wake's departure from that continuation acts:
u'/U = (1/pi) PV int_1^inf dh'(xi)/(x - xi) dxi. Three wake models: (a) the wake's displacement frozen at its
trailing-edge value; (b), (c) relaxing exponentially toward the momentum thickness over 0.5 and 0.1 L_p. A local
Thwaites/Falkner-Skan sensitivity turns u' and m = x du'/dx into dCf/Cf ~ 1.5 u' + 3.2 m. An order-of-magnitude
estimate, not a reference: it is reported beside the errors and never subtracted.
"""
import math

Re = 3e5
c = 1.7208 / math.sqrt(Re)    # delta* = c sqrt(x)
th = 0.664 / math.sqrt(Re)    # far-wake delta* -> theta(L_p)

def hp_wake(xi, model):
    """The wake body's slope minus the sqrt(x) continuation's, c/(2 sqrt(xi))."""
    if model == "a":
        hw = 0.0
    else:
        lam = {"b": 0.5, "c": 0.1}[model]
        hw = -(c - th) / lam * math.exp(-(xi - 1) / lam)
    return hw - c / (2 * math.sqrt(xi))

def uprime(x, model, N=200000, Xmax=200.0):
    """u'/U on the plate at x (< 1), substituting xi = 1 + t^2."""
    s = 0.0
    T = math.sqrt(Xmax - 1)
    dt = T / N
    for i in range(N):
        t = (i + 0.5) * dt
        xi = 1 + t * t
        s += hp_wake(xi, model) / (x - xi) * 2 * t * dt
    return s / math.pi

if __name__ == "__main__":
    for model in ("a", "b", "c"):
        print(f"wake model {model}")
        for x_m in (0.1, 0.2, 0.3, 0.5, 0.8, 1.5, 2.0):
            x = x_m / 3.0
            u = uprime(x, model)
            dx = 1e-3
            m = x * (uprime(x + dx, model) - uprime(x - dx, model)) / (2 * dx)
            print(f"  x = {x_m:.1f} m (x/L_p {x:.3f}): u'/U = {u:.2e}, m = {m:.2e}, dCf/Cf ~ {100 * (1.5 * u + 3.2 * m):.2f} %")
