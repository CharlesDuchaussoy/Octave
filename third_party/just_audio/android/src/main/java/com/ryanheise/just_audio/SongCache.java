package com.ryanheise.just_audio;

import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.media3.common.C;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.cache.Cache;
import androidx.media3.datasource.cache.CacheDataSink;
import androidx.media3.datasource.cache.CacheDataSource;
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor;
import androidx.media3.datasource.cache.SimpleCache;
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy;
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy;
import java.io.File;
import java.util.ArrayList;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Songs kept on the phone while they are streamed. Added for Octave, see OCTAVE.md. */
@SuppressWarnings("UnsafeOptInUsageError")
final class SongCache {
    private static final String TAG = "SongCache";
    private static final String MARK = "octave-cache=";
    private static final long MAX_BYTES = 500L * 1024 * 1024;
    // What is lost when a song stops being fetched: the app ends, or Next is pressed.
    private static final long FRAGMENT_BYTES = 512L * 1024;

    private static SimpleCache cache;
    private static final ExecutorService removals = Executors.newSingleThreadExecutor();

    private SongCache() {}

    /** The key of the song at this address, or null when it must not be kept. */
    static String key(Uri uri) {
        String mark = uri == null ? null : uri.getFragment();
        if (mark == null || !mark.startsWith(MARK)) return null;
        String key = mark.substring(MARK.length());
        return key.isEmpty() ? null : key;
    }

    static Uri address(Uri uri) {
        return key(uri) == null ? uri : uri.buildUpon().fragment(null).build();
    }

    private static synchronized Cache get(Context context) {
        if (cache == null) {
            Context app = context.getApplicationContext();
            cache = new SimpleCache(new File(app.getCacheDir(), "octave_songs"),
                    new LeastRecentlyUsedCacheEvictor(MAX_BYTES), new StandaloneDatabaseProvider(app));
        }
        return cache;
    }

    static DataSource.Factory factory(Context context, DefaultHttpDataSource.Factory http) {
        Cache songs = get(context);
        return new CacheDataSource.Factory()
            .setCache(songs)
            .setCacheWriteDataSinkFactory(new CacheDataSink.Factory()
                .setCache(songs).setFragmentSize(FRAGMENT_BYTES))
            .setUpstreamDataSourceFactory(http.setContentTypePredicate(SongCache::isAudio))
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR);
    }

    /** Subsonic errors and the pages of public networks come with HTTP 200. */
    private static boolean isAudio(String contentType) {
        if (contentType == null) return true;
        String type = contentType.toLowerCase(Locale.ROOT);
        return !type.startsWith("text/") && !type.contains("json") && !type.contains("xml");
    }

    /** A refusal is final: the same question gets the same answer. */
    static LoadErrorHandlingPolicy errors() {
        return new DefaultLoadErrorHandlingPolicy() {
            @Override
            public long getRetryDelayMsFor(LoadErrorInfo info) {
                for (Throwable e = info.exception; e != null; e = e.getCause()) {
                    if (e instanceof HttpDataSource.InvalidContentTypeException) return C.TIME_UNSET;
                }
                return super.getRetryDelayMsFor(info);
            }
        };
    }

    /** Runs {@code done} on the main thread. */
    static void clear(Context context, Runnable done) {
        final Context app = context.getApplicationContext();
        removals.execute(() -> {
            try {
                Cache songs = get(app);
                for (String key : new ArrayList<>(songs.getKeys())) songs.removeResource(key);
            } catch (Exception e) {
                Log.w(TAG, "not cleared", e);
            }
            new Handler(Looper.getMainLooper()).post(done);
        });
    }

    static void forget(Context context, String key) {
        final Context app = context.getApplicationContext();
        removals.execute(() -> {
            try {
                get(app).removeResource(key);
            } catch (Exception e) {
                Log.w(TAG, "not forgotten", e);
            }
        });
    }
}
