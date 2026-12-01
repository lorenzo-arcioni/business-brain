from __future__ import annotations

import math
from collections.abc import Sequence

from scipy.stats import beta as _beta

from brain.common.types import Estimate


def beta_posterior(successes: int, trials: int, prior_a: float, prior_b: float) -> Estimate:
    """Posteriore Beta-Binomiale: media e intervallo credibile 80% (quantili 0,1 e 0,9)."""
    if prior_a <= 0 or prior_b <= 0:
        raise ValueError("I parametri del prior devono essere positivi")
    if trials < 0 or successes < 0 or successes > trials:
        raise ValueError("Successi e prove non coerenti")
    a = prior_a + successes
    b = prior_b + trials - successes
    lo = float(_beta.ppf(0.1, a, b))
    hi = float(_beta.ppf(0.9, a, b))
    return Estimate(mean=a / (a + b), lo80=lo, hi80=hi, n=trials, status="ok")


def insufficient(n: int) -> Estimate:
    return Estimate(n=n, status="insufficient")


def ewma_levels(values: Sequence[float], alpha: float) -> list[float]:
    """Livello della media mobile esponenziale dopo ogni osservazione (il primo = prima osservazione)."""
    if not values:
        raise ValueError("Serie vuota")
    if not 0 < alpha <= 1:
        raise ValueError("alpha deve stare in (0, 1]")
    levels = [float(values[0])]
    for v in values[1:]:
        levels.append(alpha * float(v) + (1 - alpha) * levels[-1])
    return levels


def ewma(values: Sequence[float], alpha: float) -> float:
    return ewma_levels(values, alpha)[-1]


def log_ratio_std(observed: Sequence[float], predicted: Sequence[float], min_sigma: float) -> float:
    """Deviazione standard dei log(osservato/previsto) (solo coppie positive), con un minimo."""
    ratios = [math.log(o / p) for o, p in zip(observed, predicted) if o > 0 and p > 0]
    if len(ratios) < 2:
        return min_sigma
    mean = sum(ratios) / len(ratios)
    var = sum((r - mean) ** 2 for r in ratios) / (len(ratios) - 1)
    return max(math.sqrt(var), min_sigma)
