#include <errno.h>
#include <utime.h>
#include <time.h>
#include <stdio.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif
#include "brl.mod/blitz.mod/blitz.h"

static unsigned long bmk_next_output_id(void) {
#ifdef _WIN32
	static volatile LONG counter;
	return (unsigned long)InterlockedIncrement(&counter);
#else
	static unsigned long counter;
	return ++counter;
#endif
}

BBString * bmk_temporary_output_path(BBString * publishedPath) {
	char * published = (char *)bbStringToUTF8String(publishedPath);
	size_t capacity = strlen(published) + 80;
	char * temporary = bbMemAlloc(capacity);
#ifdef _WIN32
	unsigned long processId = (unsigned long)GetCurrentProcessId();
#else
	unsigned long processId = (unsigned long)getpid();
#endif
	unsigned long ordinal = bmk_next_output_id();
	snprintf(temporary, capacity, "%s.bmk-tmp-%lu-%lu", published, processId, ordinal);
	BBString * result = bbStringFromUTF8String((const unsigned char *)temporary);
	bbMemFree(temporary);
	bbMemFree(published);
	return result;
}

BBString * bmk_temporary_staging_path(BBString * buildRoot) {
	char * root = (char *)bbStringToUTF8String(buildRoot);
	size_t capacity = strlen(root) + 48;
	char * temporary = bbMemAlloc(capacity);
#ifdef _WIN32
	unsigned long processId = (unsigned long)GetCurrentProcessId();
#else
	unsigned long processId = (unsigned long)getpid();
#endif
	unsigned long ordinal = bmk_next_output_id();
	snprintf(temporary, capacity, "%s/.s-%lx-%lx", root, processId, ordinal);
	BBString * result = bbStringFromUTF8String((const unsigned char *)temporary);
	bbMemFree(temporary);
	bbMemFree(root);
	return result;
}

void bmx_setfiletimenow(BBString * path) {
	char * p = (char *)bbStringToUTF8String(path);
	struct utimbuf times;
	
	times.actime = time(NULL);
	times.modtime = time(NULL); 

	utime(p, &times);
	
	bbMemFree(p);
}

#ifdef _WIN32
static int bmk_is_lock_error(DWORD error) {
	return error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION;
}

static int bmk_retry_file_operation(int locked, int attempt) {
	if (!locked || attempt >= 10) return 0;
	Sleep(100);
	return 1;
}

/* Some Windows filesystems report a blocked replacement as access denied. Test
 * delete sharing separately so ordinary permission errors still fail promptly. */
static int bmk_file_is_locked(const BBChar * path) {
	HANDLE handle = CreateFileW((const WCHAR *)path, DELETE,
		FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
	if (handle == INVALID_HANDLE_VALUE) return bmk_is_lock_error(GetLastError());
	CloseHandle(handle);
	return 0;
}

static BBString * bmk_file_error(DWORD error) {
	char prefix[40];
	snprintf(prefix, sizeof(prefix), "Win32 error %lu", (unsigned long)error);
	WCHAR message[512];
	DWORD length = FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
		NULL, error, 0, message, sizeof(message) / sizeof(message[0]), NULL);
	while (length && (message[length - 1] == L'\r' || message[length - 1] == L'\n')) --length;
	if (!length) return bbStringFromCString(prefix);
	message[length] = 0;
	return bbStringConcat(bbStringConcat(bbStringFromCString(prefix), bbStringFromCString(": ")),
		bbStringFromWString((const BBChar *)message));
}
#else
static BBString * bmk_file_error(int error) {
	char message[256];
	snprintf(message, sizeof(message), "errno %d: %s", error, strerror(error));
	return bbStringFromCString(message);
}
#endif

BBString * bmk_copy_native_file(BBString *src, BBString *dest) {
#ifdef _WIN32
	BBChar *from = bbStringToWString(src);
	BBChar *to = bbStringToWString(dest);
	DWORD error = ERROR_SUCCESS;
	if (!CopyFileW((const WCHAR *)from, (const WCHAR *)to, TRUE)) {
		error = GetLastError();
	} else {
		/* A staged copy of a read-only library must still be removable. */
		SetFileAttributesW((const WCHAR *)to, FILE_ATTRIBUTE_NORMAL);
	}
	bbMemFree(from);
	bbMemFree(to);
	return error ? bmk_file_error(error) : &bbEmptyString;
#else
	return bmk_file_error(ENOSYS);
#endif
}

BBString * bmk_atomic_replace(BBString * temporaryPath, BBString * publishedPath) {
#ifdef _WIN32
	BBChar * temporary = bbStringToWString(temporaryPath);
	BBChar * published = bbStringToWString(publishedPath);
	DWORD error;
	for (int attempt = 0; ; ++attempt) {
		if (MoveFileExW((const WCHAR *)temporary, (const WCHAR *)published,
				MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
			error = ERROR_SUCCESS;
			break;
		}
		error = GetLastError();
		int locked = bmk_is_lock_error(error);
		if (error == ERROR_ACCESS_DENIED) {
			locked = bmk_file_is_locked(published) || bmk_file_is_locked(temporary);
		}
		if (!bmk_retry_file_operation(locked, attempt)) break;
	}
#else
	char * temporary = (char *)bbStringToUTF8String(temporaryPath);
	char * published = (char *)bbStringToUTF8String(publishedPath);
	int error = rename(temporary, published) == 0 ? 0 : errno;
#endif

	bbMemFree(temporary);
	bbMemFree(published);
	return error ? bmk_file_error(error) : &bbEmptyString;
}

BBString * bmk_remove_cache_key(BBString * path) {
#ifdef _WIN32
	BBChar * nativePath = bbStringToWString(path);
	DWORD error;
	for (int attempt = 0; ; ++attempt) {
		if (DeleteFileW((const WCHAR *)nativePath)) {
			error = ERROR_SUCCESS;
			break;
		}
		error = GetLastError();
		if (!bmk_retry_file_operation(bmk_is_lock_error(error), attempt)) break;
	}
	bbMemFree(nativePath);
	if (error == ERROR_SUCCESS || error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND) {
		return &bbEmptyString;
	}
#else
	char * nativePath = (char *)bbStringToUTF8String(path);
	int error = unlink(nativePath) == 0 ? 0 : errno;
	bbMemFree(nativePath);
	if (!error || error == ENOENT) return &bbEmptyString;
#endif
	return bmk_file_error(error);
}
