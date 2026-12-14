import QtQuick

// Line + area sparkline. values: numbers; max: fixed ceiling or 0 for auto.
Canvas {
    id: c
    property var values: []
    property var values2: []        // optional second series (drawn as line only)
    property real max: 0
    property color stroke: Theme.accent
    property color stroke2: Theme.net
    property int slots: 60
    implicitHeight: 54
    onValuesChanged: requestPaint()
    onValues2Changed: requestPaint()
    onStrokeChanged: requestPaint()
    onWidthChanged: requestPaint()

    function ceiling() {
        if (max > 0) return max;
        let m = 1;
        values.concat(values2).forEach(v => { if (v > m) m = v; });
        return m * 1.15;
    }
    function path(ctx, vals, mx) {
        const step = width / (slots - 1), off = slots - vals.length;
        vals.forEach((v, i) => {
            const x = (off + i) * step, y = height - 1 - (v / mx) * (height - 2);
            if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
        });
    }
    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        // baseline grid
        ctx.strokeStyle = Theme.a(Theme.line, 0.9);
        ctx.lineWidth = 1;
        for (let g = 1; g < 4; g++) { const y = Math.round(height * g / 4) + 0.5; ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(width, y); ctx.stroke(); }
        if (values.length < 2) return;
        const mx = ceiling();
        ctx.beginPath(); path(ctx, values, mx);
        ctx.lineTo(width, height); ctx.lineTo((slots - values.length) * width / (slots - 1), height); ctx.closePath();
        ctx.fillStyle = Theme.a(stroke, 0.16); ctx.fill();
        ctx.beginPath(); path(ctx, values, mx);
        ctx.strokeStyle = stroke; ctx.lineWidth = 1.5; ctx.stroke();
        if (values2.length > 1) {
            ctx.beginPath(); path(ctx, values2, mx);
            ctx.strokeStyle = stroke2; ctx.lineWidth = 1.2; ctx.stroke();
        }
    }
}
