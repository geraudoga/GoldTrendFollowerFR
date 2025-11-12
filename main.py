"""Entry point for running the autonomous trading robot prototype."""
from __future__ import annotations

import asyncio
import logging

from bot.controller import build_default_controller


async def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )
    controller = build_default_controller()
    await controller.run()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        logging.getLogger(__name__).info("Terminated by user")
