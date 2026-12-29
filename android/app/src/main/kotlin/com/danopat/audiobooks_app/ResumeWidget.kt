package com.danopat.audiobooks_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import com.ryanheise.audioservice.MediaButtonReceiver
import es.antonborri.home_widget.HomeWidgetProvider

/** The current book on the home screen, with a button that plays it without opening the app. */
class ResumeWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val views = views(context, widgetData)
        for (id in appWidgetIds) appWidgetManager.updateAppWidget(id, views)
    }

    private fun views(context: Context, data: SharedPreferences): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.resume_widget)
        val title = data.getString("title", null)
        val playing = data.getBoolean("playing", false)
        val some = if (title == null) View.GONE else View.VISIBLE

        views.setTextViewText(
            R.id.widget_title,
            title ?: context.getString(R.string.widget_empty),
        )
        views.setTextViewText(R.id.widget_left, data.getString("left", ""))
        views.setProgressBar(R.id.widget_progress, 100, data.getInt("percent", 0), false)
        for (id in intArrayOf(R.id.widget_left, R.id.widget_progress, R.id.widget_button)) {
            views.setViewVisibility(id, some)
        }
        views.setImageViewResource(
            R.id.widget_button,
            if (playing) R.drawable.widget_pause else R.drawable.widget_play,
        )
        views.setContentDescription(
            R.id.widget_button,
            context.getString(if (playing) R.string.widget_pause else R.string.widget_play),
        )

        val cover = data.getString("cover", null)?.let(::rounded)
        views.setViewVisibility(R.id.widget_cover, if (cover == null) View.GONE else View.VISIBLE)
        if (cover != null) views.setImageViewBitmap(R.id.widget_cover, cover)

        context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
            views.setOnClickPendingIntent(
                R.id.widget_root,
                PendingIntent.getActivity(context, 0, it, FLAGS),
            )
        }
        views.setOnClickPendingIntent(R.id.widget_button, playPause(context))
        return views
    }

    /**
     * The same signal as a headphone button. It reaches the player when it is running, and starts
     * it when it is not.
     */
    private fun playPause(context: Context): PendingIntent {
        val intent = Intent(Intent.ACTION_MEDIA_BUTTON)
            .setComponent(ComponentName(context, MediaButtonReceiver::class.java))
            .putExtra(
                Intent.EXTRA_KEY_EVENT,
                KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE),
            )
        return PendingIntent.getBroadcast(context, 1, intent, FLAGS)
    }

    /** The cover as a small square with round corners, or null if it can't be read. */
    private fun rounded(path: String): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val options = BitmapFactory.Options().apply {
            inSampleSize = maxOf(1, minOf(bounds.outWidth, bounds.outHeight) / COVER)
        }
        val image = BitmapFactory.decodeFile(path, options) ?: return null
        val scale = COVER.toFloat() / minOf(image.width, image.height)
        val shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        shader.setLocalMatrix(
            Matrix().apply {
                setScale(scale, scale)
                postTranslate((COVER - image.width * scale) / 2, (COVER - image.height * scale) / 2)
            },
        )
        val out = Bitmap.createBitmap(COVER, COVER, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        paint.shader = shader
        val side = COVER.toFloat()
        Canvas(out).drawRoundRect(RectF(0f, 0f, side, side), side / 10, side / 10, paint)
        return out
    }

    private companion object {
        const val COVER = 240
        const val FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    }
}
