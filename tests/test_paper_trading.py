from bot.exchange import PaperTradingClient


def test_equity_marks_to_market():
    client = PaperTradingClient(initial_balance=1000.0)
    client.mark_price("XAUUSDT", 100.0)
    client.market_buy("XAUUSDT", 5)

    assert client.balance == 500.0
    client.mark_price("XAUUSDT", 110.0)

    assert client.equity == 500.0 + 5 * 110.0


def test_stop_loss_triggered_on_price_update():
    client = PaperTradingClient(initial_balance=500.0)
    client.mark_price("XAUUSDT", 50.0)
    client.market_buy("XAUUSDT", 5, stop_loss=45.0, take_profit=70.0)

    # Trigger stop loss
    client.mark_price("XAUUSDT", 44.0)

    position = client.get_position("XAUUSDT")
    assert position.size == 0
    assert client.balance > 0


def test_invalid_trade_sizes_raise():
    client = PaperTradingClient(initial_balance=100.0)
    client.mark_price("XAUUSDT", 10.0)

    try:
        client.market_buy("XAUUSDT", 0)
    except ValueError:
        pass
    else:
        raise AssertionError("Expected ValueError for zero buy size")

    client.market_buy("XAUUSDT", 5)

    try:
        client.market_sell("XAUUSDT", 0)
    except ValueError:
        pass
    else:
        raise AssertionError("Expected ValueError for zero sell size")
