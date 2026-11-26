"""
IOSCA Community Bot - Main Entry Point
Includes environment validation and restart logic
"""

import argparse
import os
import sys
import threading
import time
from datetime import datetime
from pathlib import Path

try:
    from dotenv import load_dotenv
    load_dotenv()
except Exception:
    pass

# Add the current directory to Python path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

def _as_bool(value, default=True):
    if value is None:
        return default
    return str(value).strip().lower() in {"1", "true", "yes", "on"}

def check_environment():
    """Check if all required environment variables are set."""
    required_vars = ["DISCORD_BOT_TOKEN"]
    db_vars = ["SUPABASE_DB_URL or SUPABASE_POOLER_URL"]

    missing = [var for var in required_vars if not os.getenv(var)]
    db_missing = [var for var in db_vars if not (os.getenv("SUPABASE_DB_URL") or os.getenv("SUPABASE_POOLER_URL"))]

    if missing or db_missing:
        print("Missing required environment variables:")
        for var in missing + db_missing:
            print(f"  - {var}")
        print("Please set these variables before starting the bot.")
        return False

    print("Database configuration is set.")
    return True


def start_bot_simple():
    """Start the bot without restart logic."""
    if not check_environment():
        return False

    try:
        print("Starting IOSCA Community Bot...")
        from ios_bot import main
        main()
        return True
    except KeyboardInterrupt:
        print("Received keyboard interrupt. Stopping bot...")
        return True
    except Exception as e:
        print(f"Critical error starting bot: {e}")
        return False

def start_bot_with_restarts(max_restarts=3, restart_delay=30):
    """Start the bot with automatic restart logic."""
    if not check_environment():
        return False

    restart_count = 0

    while restart_count < max_restarts:
        try:
            print(f"\n{'=' * 50}")
            print(f"Starting IOSCA Community Bot (Attempt {restart_count + 1}/{max_restarts})")
            print(f"Time: {datetime.now()}")
            print(f"{'=' * 50}")

            from ios_bot import main
            main()

            print("Bot exited normally. Not restarting.")
            break

        except KeyboardInterrupt:
            print("Received keyboard interrupt. Stopping bot...")
            break
        except SystemExit as e:
            if e.code == 0:
                print("Bot exited normally. Not restarting.")
                break
            if e.code == 1:
                print("Bot exited with configuration error. Not restarting.")
                break
            print(f"Bot exited with code {e.code}")
        except Exception as e:
            print(f"Bot crashed with error: {e}")

            restart_count += 1

            if restart_count < max_restarts:
                print(f"Waiting {restart_delay} seconds before restart...")
                print(f"Restart {restart_count}/{max_restarts}")
                time.sleep(restart_delay)

                # Increase delay after each restart to prevent rapid reconnections.
                restart_delay = min(int(restart_delay * 1.5), 300)

                if "ios_bot" in sys.modules:
                    del sys.modules["ios_bot"]
            else:
                print(f"Maximum restart attempts ({max_restarts}) reached.")
                print("Please check the logs and fix any issues before restarting.")
                return False

    return True


def main():
    """Main entry point with command line argument handling."""
    parser = argparse.ArgumentParser(description="IOSCA Community Bot")
    parser.add_argument(
        "--no-restart",
        action="store_true",
        help="Start without automatic restart logic",
    )
    parser.add_argument(
        "--max-restarts",
        type=int,
        default=3,
        help="Maximum number of restart attempts (default: 3)",
    )
    parser.add_argument(
        "--restart-delay",
        type=int,
        default=30,
        help="Initial delay between restarts in seconds (default: 30)",
    )

    args = parser.parse_args()

    print("IOSCA Community Bot")
    print("=" * 50)

    if args.no_restart:
        print("Running in no-restart mode...")
        success = start_bot_simple()
    else:
        print(
            f"Running with restart protection (max: {args.max_restarts}, "
            f"delay: {args.restart_delay}s)..."
        )
        success = start_bot_with_restarts(
            args.max_restarts,
            args.restart_delay,
        )

    if success:
        print("Bot shutdown completed.")
    else:
        print("Bot failed to start properly.")
        sys.exit(1)


if __name__ == "__main__":
    main()
