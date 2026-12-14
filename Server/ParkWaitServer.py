"""Entry point PyInstaller builds ParkWaitServer.exe from."""
import multiprocessing

from parkwait_server.winapp import run

if __name__ == "__main__":
    multiprocessing.freeze_support()
    run()
