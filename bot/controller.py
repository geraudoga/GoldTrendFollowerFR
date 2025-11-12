"""High level orchestration logic for the autonomous trading robot."""
from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Dict, Iterable, Optional

from .exchange import MarketDataProvider, PaperTradingClient
from .strategy import AdaptiveMomentumStrategy, TradingDecision

logger = logging.getLogger(__name__)


@dataclass
class TradingController:
    """Coordinates data polling, strategy evaluation and order execution.

    The controller is intentionally conservative: it evaluates the strategy,
    validates that new data have been received and delegates the final order
    execution to the trading client. The implementation is designed for paper
    trading, but the :class:`PaperTradingClient` can be swapped with a real
    exchange adapter sharing the same public interface.
    """

    data_provider: MarketDataProvider
    trading_client: PaperTradingClient
    strategy: AdaptiveMomentumStrategy
    poll_interval: float = 30.0
    max_candles: int = 200
    symbols: Iterable[str] = field(default_factory=lambda: ["XAUUSDT"])
    _last_timestamp: Dict[str, datetime] = field(default_factory=dict)

    async def run(self) -> None:
        """Continuously run the trading loop until cancelled."""
        logger.info("Starting trading controller for %s", ", ".join(self.symbols))
        try:
            while True:
                await self._poll_and_trade()
                await asyncio.sleep(self.poll_interval)
        except asyncio.CancelledError:
            logger.info("Trading controller cancelled; shutting down gracefully.")
            raise

    async def _poll_and_trade(self) -> None:
        """Retrieve latest market data and execute the trading logic."""
        tasks = [self._handle_symbol(symbol) for symbol in self.symbols]
        await asyncio.gather(*tasks)

    async def _handle_symbol(self, symbol: str) -> None:
        now = datetime.utcnow()
        start = now - timedelta(minutes=self.max_candles)
        candles = await self.data_provider.fetch_candles(symbol, start=start, end=now)
        if not candles:
            logger.warning("No candles received for %s", symbol)
            return

        last_candle = candles[-1]
        self.trading_client.mark_price(symbol, last_candle.close)

        last_ts = last_candle.timestamp
        if symbol in self._last_timestamp and self._last_timestamp[symbol] == last_ts:
            logger.debug("No new candle for %s; skipping", symbol)
            return

        decision = self.strategy.evaluate(symbol, candles)
        self._execute_decision(symbol, decision, last_candle.close)
        self._last_timestamp[symbol] = last_ts

    def _execute_decision(self, symbol: str, decision: TradingDecision, price: float) -> None:
        if decision.action == "hold":
            logger.debug("Holding position for %s", symbol)
            return

        position = self.trading_client.get_position(symbol)
        equity = self.trading_client.equity
        size = self.strategy.position_sizer(symbol, price, decision, position, equity)
        if size <= 0:
            logger.debug("Strategy returned non-positive size for %s; skipping", symbol)
            return

        if decision.action == "buy":
            order = self.trading_client.market_buy(
                symbol,
                size,
                stop_loss=decision.stop_loss,
                take_profit=decision.take_profit,
            )
        elif decision.action == "sell":
            order = self.trading_client.market_sell(symbol, size)
        else:
            logger.error("Unknown action '%s' for %s", decision.action, symbol)
            return

        logger.info(
            "Executed %s on %s for size %.4f at %.2f (order id %s)",
            decision.action,
            symbol,
            size,
            price,
            order.order_id,
        )


def build_default_controller(symbols: Optional[Iterable[str]] = None) -> TradingController:
    """Factory helper wiring together the default components."""
    data_provider = MarketDataProvider()
    trading_client = PaperTradingClient(initial_balance=10_000.0)
    strategy = AdaptiveMomentumStrategy()
    return TradingController(
        data_provider=data_provider,
        trading_client=trading_client,
        strategy=strategy,
        symbols=list(symbols or ["XAUUSDT", "EURUSDT", "BTCUSDT"]),
    )
