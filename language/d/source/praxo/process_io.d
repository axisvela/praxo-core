module praxo.process_io;

import core.time : Duration, MonoTime, msecs;
import core.thread : Thread;
import std.stdio : File;

package bool waitReadable(File source, Duration timeout) {
    version (Windows) {
        import core.sys.windows.winbase : PeekNamedPipe;
        import core.sys.windows.windef : DWORD;
        auto deadline = MonoTime.currTime + timeout;
        while (MonoTime.currTime < deadline) {
            DWORD available = 0;
            if (PeekNamedPipe(source.windowsHandle, null, 0, null,
                    &available, null) == 0)
                return true;
            if (available > 0) return true;
            auto left = deadline - MonoTime.currTime;
            Thread.sleep(left < 10.msecs ? left : 10.msecs);
        }
        return false;
    } else {
        import core.sys.posix.poll : poll, pollfd, POLLIN;
        import core.stdc.errno : errno, EINTR;
        auto deadline = MonoTime.currTime + timeout;
        while (true) {
            auto left = deadline - MonoTime.currTime;
            if (left <= Duration.zero) return false;
            int waitMs = cast(int) left.total!"msecs";
            if (waitMs < 1) waitMs = 1;
            pollfd fds;
            fds.fd = source.fileno;
            fds.events = POLLIN;
            int result = poll(&fds, 1, waitMs);
            if (result > 0) return true;
            if (result == 0) return false;
            if (errno != EINTR) return false;
        }
    }
}

package int readByte(File source, out ubyte value) {
    version (Windows) {
        import core.sys.windows.winbase : ReadFile;
        import core.sys.windows.windef : DWORD, BOOL;
        DWORD count = 0;
        BOOL ok = ReadFile(source.windowsHandle, &value, 1, &count, null);
        return ok ? (count == 1 ? 1 : 0) : -1;
    } else {
        import core.sys.posix.unistd : read;
        import core.stdc.errno : errno, EINTR;
        while (true) {
            auto got = read(source.fileno, &value, 1);
            if (got >= 0) return got == 0 ? 0 : 1;
            if (errno != EINTR) return -1;
        }
    }
}
