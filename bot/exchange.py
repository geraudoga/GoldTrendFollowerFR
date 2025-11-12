"""Exchange and market data utilities."""
from __future__ import annotations

import asyncio
import json
import logging
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime
from typing import Dict, List, Optional

BASE_BINANCE_URL = "https://api.binance.com/api/v3/klines"


@dataclass
class Candle:
    """Simple OHLCV candle representation."""

    timestamp: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float


@dataclass
class Order:
    """Representation of a filled order in the simulator."""

    order_id: str
    symbol: str
    side: str
    size: float
    price: float
    timestamp: datetime


logger = logging.getLogger(__name__)


class MarketDataProvider:
    """Pulls public market data from Binance without authentication."""

    session: urllib.request.OpenerDirector

    def __init__(self) -> None:
        self.session = urllib.request.build_opener()

    async def fetch_candles(
        self, symbol: str, *, start: datetime, end: datetime, interval: str = "1m"
    ) -> List[Candle]:
        params = {
            "symbol": symbol.upper(),
            "interval": interval,
            "startTime": int(start.timestamp() * 1000),
            "endTime": int(end.timestamp() * 1000),
            "limit": 1000,
        }
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(None, self._fetch_sync, params)

    def _fetch_sync(self, params: Dict[str, int | str]) -> List[Candle]:
        query = urllib.parse.urlencode(params)
        request = urllib.request.Request(f"{BASE_BINANCE_URL}?{query}")
        try:
            with self.session.open(request, timeout=10) as response:
                raw = response.read()
        except urllib.error.URLError:
            return []
        payload = json.loads(raw)
        candles: List[Candle] = []
        for entry in payload:
            open_time = datetime.utcfromtimestamp(entry[0] / 1000)
            candles.append(
                Candle(
                    timestamp=open_time,
                    open=float(entry[1]),
                    high=float(entry[2]),
                    low=float(entry[3]),
                    close=float(entry[4]),
                    volume=float(entry[5]),
                )
            )
        return candles


@dataclass
class PaperPosition:
    symbol: str
    size: float = 0.0
    average_price: float = 0.0
    stop_loss: Optional[float] = None
    take_profit: Optional[float] = None


class PaperTradingClient:
    """Naive paper trading client tracking balances locally with basic risk controls."""

    def __init__(
        self, *, initial_balance: float = 0.0, quote_currency: str = "USDT"
    ) -> None:
        self.balance = initial_balance
        self.quote_currency = quote_currency
        self.positions: Dict[str, PaperPosition] = {}
        self._order_id = 0
        self._mark_prices: Dict[str, float] = {}

    @property
    def equity(self) -> float:
        """Return the total paper equity including marked-to-market positions."""

        unrealized = 0.0
        for symbol, position in self.positions.items():
            if position.size <= 0:
                continue
            price = self._mark_prices.get(symbol, position.average_price)
            unrealized += price * position.size
        return self.balance + unrealized

    def get_position(self, symbol: str) -> PaperPosition:
        """Return the current position for ``symbol`` (copy to avoid external mutation)."""

        position = self.positions.get(symbol)
        if position is None:
            return PaperPosition(symbol=symbol)
        return PaperPosition(
            symbol=position.symbol,
            size=position.size,
            average_price=position.average_price,
            stop_loss=position.stop_loss,
            take_profit=position.take_profit,
        )

    def mark_price(self, symbol: str, price: float) -> None:
        if price <= 0:
            return
        self._mark_prices[symbol] = price
        position = self.positions.get(symbol)
        if not position or position.size <= 0:
            return
        if position.stop_loss and price <= position.stop_loss:
            logger.info("Stop loss triggered for %s at %.2f", symbol, price)
            self.market_sell(symbol, position.size)
            return
        if position.take_profit and price >= position.take_profit:
            logger.info("Take profit triggered for %s at %.2f", symbol, price)
            self.market_sell(symbol, position.size)

    def market_buy(
        self,
        symbol: str,
        size: float,
        *,
        stop_loss: Optional[float] = None,
        take_profit: Optional[float] = None,
    ) -> Order:
        if size <= 0:
            raise ValueError("Cannot execute non-positive buy size")
        price = self._reference_price(symbol)
        cost = price * size
        if cost > self.balance:
            raise ValueError("Insufficient balance for paper trade")
        self.balance -= cost
        position = self.positions.setdefault(symbol, PaperPosition(symbol=symbol))
        position.average_price = self._weighted_average(position, price, size)
        position.size += size
        position.stop_loss = stop_loss
        position.take_profit = take_profit
        return self._create_order(symbol, "buy", size, price)

    def market_sell(self, symbol: str, size: float) -> Order:
        if size <= 0:
            raise ValueError("Cannot execute non-positive sell size")
        position = self.positions.setdefault(symbol, PaperPosition(symbol=symbol))
        if size > position.size:
            size = position.size
        price = self._reference_price(symbol)
        self.balance += price * size
        position.size -= size
        if position.size <= 0:
            position.size = 0.0
            position.average_price = 0.0
            position.stop_loss = None
            position.take_profit = None
        return self._create_order(symbol, "sell", size, price)

    def _create_order(self, symbol: str, side: str, size: float, price: float) -> Order:
        self._order_id += 1
        return Order(
            order_id=f"paper-{self._order_id}",
            symbol=symbol,
            side=side,
            size=size,
            price=price,
            timestamp=datetime.utcnow(),
        )

    def _reference_price(self, symbol: str) -> float:
        if symbol in self._mark_prices:
            return self._mark_prices[symbol]
        position = self.positions.get(symbol)
        if position and position.average_price > 0:
            return position.average_price
        return 1.0

    @staticmethod
    def _weighted_average(position: PaperPosition, price: float, size: float) -> float:
        total_cost = position.average_price * position.size + price * size
        total_size = position.size + size
        if total_size == 0:
            return 0.0
        return total_cost / total_size
