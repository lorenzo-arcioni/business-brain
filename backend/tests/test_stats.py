import pytest
from scipy.stats import beta

from brain.common.stats import beta_posterior, ewma, ewma_levels, insufficient, log_ratio_std


def test_a5_beta_binomial():
    e = beta_posterior(3, 10, 2, 8)
    assert e.status == "ok" and e.n == 10 and e.mean == pytest.approx(0.25)
    assert e.lo80 == pytest.approx(beta.ppf(0.1, 5, 15)) and e.hi80 == pytest.approx(beta.ppf(0.9, 5, 15))


def test_interval_shrinks_with_n():
    small, big = beta_posterior(3, 10, 2, 8), beta_posterior(30, 100, 2, 8)
    assert (big.hi80 - big.lo80) < (small.hi80 - small.lo80)


def test_invalid_inputs_and_insufficient():
    with pytest.raises(ValueError):
        beta_posterior(5, 3, 2, 8)
    with pytest.raises(ValueError):
        beta_posterior(1, 3, 0, 8)
    e = insufficient(4)
    assert e.status == "insufficient" and e.mean is None and e.n == 4


def test_ewma_and_log_ratio_std():
    assert ewma([4, 4, 4], 0.3) == pytest.approx(4.0)
    assert ewma_levels([10, 0], 0.5) == [10.0, 5.0]
    assert log_ratio_std([4, 4], [4, 4], 0.25) == 0.25
    assert log_ratio_std([1], [1], 0.25) == 0.25
    assert log_ratio_std([1, 2, 4], [1, 1, 1], 0.01) > 0.25
