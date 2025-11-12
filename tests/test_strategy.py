from datetime import datetime, timedelta

import pytest

from bot.strategy import AdaptiveMomentumStrategy, TradingDecision
from bot.exchange import Candle, PaperPosition


def build_candles(prices):
    start = datetime(2023, 1, 1, 0, 0)
    candles = []
    for idx, price in enumerate(prices):
        ts = start + timedelta(minutes=idx)
        candles.append(
            Candle(
                timestamp=ts,
                open=price * 0.995,
                high=price * 1.01,
                low=price * 0.99,
                close=price,
                volume=100.0 + idx,
            )
        )
    return candles


def test_strategy_generates_buy_signal_with_risk_targets():
    strategy = AdaptiveMomentumStrategy(
        fast_window=3,
        slow_window=5,
        volatility_window=5,
        min_volatility_ratio=1e-6,
    )
    prices = [100 + 5 * i for i in range(10)]
    candles = build_candles(prices)

    decision = strategy.evaluate("XAUUSDT", candles)

    assert decision.action == "buy"
    assert decision.stop_loss is not None
    assert decision.take_profit is not None

    position = PaperPosition(symbol="XAUUSDT")
    price = candles[-1].close
    size = strategy.position_sizer("XAUUSDT", price, decision, position, equity=10_000)

    assert size > 0
    assert decision.stop_loss < price < decision.take_profit


def test_strategy_sell_returns_full_position():
    strategy = AdaptiveMomentumStrategy()
    decision = TradingDecision(action="sell", confidence=0.8)
    position = PaperPosition(symbol="XAUUSDT", size=1.5, average_price=1800.0)

    size = strategy.position_sizer("XAUUSDT", 1800.0, decision, position, equity=10_000)

    assert pytest.approx(size, rel=1e-9) == position.size
