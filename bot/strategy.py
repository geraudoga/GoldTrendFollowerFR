"""Strategy module combining indicators and risk management."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable, List

from .exchange import Candle, PaperPosition


@dataclass
class TradingDecision:
    """Represents an action proposed by the strategy."""

    action: str
    confidence: float
    stop_loss: float | None = None
    take_profit: float | None = None


@dataclass
class AdaptiveMomentumStrategy:
    """Evaluate candles and produce trading decisions.

    The strategy is intentionally simplistic: it computes moving averages and a
    volatility filter to avoid trading in quiet markets. It also exposes a
    ``position_sizer`` helper used by the controller when constructing orders.
    """

    fast_window: int = 12
    slow_window: int = 48
    volatility_window: int = 20
    max_allocation: float = 0.1
    stop_loss_multiple: float = 1.5
    take_profit_multiple: float = 3.0
    min_volatility_ratio: float = 0.0005

    def evaluate(self, symbol: str, candles: Iterable[Candle]) -> TradingDecision:
        series = list(candles)
        closes = [candle.close for candle in series]
        if len(closes) < max(self.fast_window, self.slow_window, self.volatility_window):
            return TradingDecision("hold", 0.0)

        fast_ma = self._moving_average(closes, self.fast_window)
        slow_ma = self._moving_average(closes, self.slow_window)
        window = series[-self.volatility_window :]
        volatility = self._average_true_range(window)
        last_close = series[-1].close

        volatility_ratio = (volatility / last_close) if last_close else 0.0

        if volatility_ratio <= self.min_volatility_ratio:
            return TradingDecision("hold", 0.0)

        momentum = (fast_ma - slow_ma) / slow_ma if slow_ma else 0.0
        confidence = min(
            max(momentum / (volatility_ratio or 1e-6), -1.0),
            1.0,
        )

        if confidence > 0.1:
            stop_loss = last_close - volatility * self.stop_loss_multiple
            take_profit = last_close + volatility * self.take_profit_multiple
            return TradingDecision("buy", confidence, stop_loss=stop_loss, take_profit=take_profit)
        if confidence < -0.1:
            return TradingDecision("sell", -confidence)
        return TradingDecision("hold", 0.0)

    def position_sizer(
        self,
        symbol: str,
        price: float,
        decision: TradingDecision,
        position: PaperPosition,
        equity: float,
    ) -> float:
        if price <= 0 or equity <= 0:
            return 0.0

        if decision.action == "sell":
            return position.size

        risk_fraction = min(max(decision.confidence, 0.0), 1.0) * self.max_allocation
        target_value = equity * risk_fraction
        target_size = target_value / price
        additional_size = max(target_size - position.size, 0.0)
        return additional_size

    @staticmethod
    def _moving_average(values: List[float], window: int) -> float:
        if len(values) < window or window <= 0:
            return 0.0
        return sum(values[-window:]) / window

    @staticmethod
    def _average_true_range(candles: List[Candle]) -> float:
        if len(candles) < 2:
            return 0.0
        true_ranges: List[float] = []
        previous_close = candles[0].close
        for candle in candles[1:]:
            tr = max(
                candle.high - candle.low,
                abs(candle.high - previous_close),
                abs(candle.low - previous_close),
            )
            true_ranges.append(tr)
            previous_close = candle.close
        if not true_ranges:
            return 0.0
        return sum(true_ranges) / len(true_ranges)
