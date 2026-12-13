package com.flyu518.openvpn;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.util.AttributeSet;
import android.view.View;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

public final class TrafficChartView extends View {
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF chartRect = new RectF();
    private final Path downPath = new Path();
    private final Path upPath = new Path();
    private final List<Float> downRates = new ArrayList<>();
    private final List<Float> upRates = new ArrayList<>();

    public TrafficChartView(Context context, AttributeSet attrs) {
        super(context, attrs);
        textPaint.setTypeface(android.graphics.Typeface.DEFAULT);
    }

    public void setTraffic(List<Float> down, List<Float> up) {
        downRates.clear();
        upRates.clear();
        if (down != null) downRates.addAll(down);
        if (up != null) upRates.addAll(up);
        invalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        final float width = getWidth();
        final float height = getHeight();
        final float radius = dp(8);
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(getResources().getColor(R.color.window_background, getContext().getTheme()));
        canvas.drawRoundRect(0, 0, width, height, radius, radius, paint);
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(dp(1));
        paint.setColor(getResources().getColor(R.color.line, getContext().getTheme()));
        canvas.drawRoundRect(0.5f, 0.5f, width - 0.5f, height - 0.5f,
            radius, radius, paint);

        textPaint.setTextSize(sp(11));
        textPaint.setStyle(Paint.Style.FILL);
        int textColor = getResources().getColor(R.color.muted, getContext().getTheme());
        int downColor = getResources().getColor(R.color.accent, getContext().getTheme());
        int upColor = getResources().getColor(R.color.green, getContext().getTheme());

        paint.setStyle(Paint.Style.FILL);
        paint.setColor(downColor);
        canvas.drawCircle(dp(14), dp(16), dp(3), paint);
        textPaint.setColor(textColor);
        canvas.drawText("下行", dp(21), dp(20), textPaint);
        paint.setColor(upColor);
        canvas.drawCircle(dp(58), dp(16), dp(3), paint);
        textPaint.setColor(textColor);
        canvas.drawText("上行", dp(65), dp(20), textPaint);
        textPaint.setTextAlign(Paint.Align.RIGHT);
        canvas.drawText("最近 60 秒", width - dp(12), dp(20), textPaint);
        textPaint.setTextAlign(Paint.Align.LEFT);

        chartRect.set(dp(12), dp(30), width - dp(12), height - dp(24));
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(dp(1));
        paint.setColor(getResources().getColor(R.color.line, getContext().getTheme()));
        canvas.drawLine(chartRect.left, chartRect.bottom,
            chartRect.right, chartRect.bottom, paint);
        canvas.drawLine(chartRect.left, chartRect.top,
            chartRect.right, chartRect.top, paint);

        if (downRates.isEmpty() && upRates.isEmpty()) {
            textPaint.setColor(textColor);
            textPaint.setTextAlign(Paint.Align.CENTER);
            canvas.drawText("连接后显示流量走势",
                chartRect.centerX(), chartRect.centerY() + dp(4), textPaint);
            textPaint.setTextAlign(Paint.Align.LEFT);
            return;
        }

        final int count = Math.max(downRates.size(), upRates.size());
        float maxRate = 1f;
        for (float value : downRates) maxRate = Math.max(maxRate, value);
        for (float value : upRates) maxRate = Math.max(maxRate, value);
        buildPath(downPath, downRates, count, maxRate);
        buildPath(upPath, upRates, count, maxRate);

        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(dp(2));
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeJoin(Paint.Join.ROUND);
        paint.setColor(downColor);
        canvas.drawPath(downPath, paint);
        paint.setColor(upColor);
        canvas.drawPath(upPath, paint);

        textPaint.setTextAlign(Paint.Align.RIGHT);
        textPaint.setColor(textColor);
        final float down = last(downRates);
        final float up = last(upRates);
        canvas.drawText("↓ " + formatRate(down) + "    ↑ " + formatRate(up),
            width - dp(12), height - dp(7), textPaint);
        textPaint.setTextAlign(Paint.Align.LEFT);
    }

    private void buildPath(Path path, List<Float> values, int count, float maxRate) {
        path.reset();
        if (values.isEmpty()) return;
        final float step = count <= 1
            ? 0 : chartRect.width() / (count - 1);
        final int offset = count - values.size();
        for (int index = 0; index < values.size(); index++) {
            final float x = chartRect.left + step * (offset + index);
            final float y = chartRect.bottom -
                chartRect.height() * Math.min(1f, values.get(index) / maxRate);
            if (index == 0) path.moveTo(x, y);
            else path.lineTo(x, y);
        }
    }

    private float last(List<Float> values) {
        return values.isEmpty() ? 0f : values.get(values.size() - 1);
    }

    private String formatRate(float bytesPerSecond) {
        if (bytesPerSecond < 1024) {
            return String.format(Locale.US, "%.0f B/s", bytesPerSecond);
        }
        if (bytesPerSecond < 1024 * 1024) {
            return String.format(Locale.US, "%.1f KB/s", bytesPerSecond / 1024f);
        }
        return String.format(Locale.US, "%.1f MB/s",
            bytesPerSecond / (1024f * 1024f));
    }

    private float dp(float value) {
        return value * getResources().getDisplayMetrics().density;
    }

    private float sp(float value) {
        return value * getResources().getDisplayMetrics().scaledDensity;
    }
}
