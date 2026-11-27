.pragma library

// Words for AppDataUsage's numbers, shared by the Data usage page and an app's permission dialog.

/** A byte count as the locale writes it, in IEC units ("1.2 MiB"). */
function size(bytes) {
    return Qt.locale().formattedDataSize(bytes, 1, 0 /* Locale.DataSizeIecFormat */);
}

/** "1.2 MiB · 12% mobile · 42 requests": the mobile share only when some went over a cellular connection. */
function line(total, mobile, requests) {
    var parts = [size(total)];
    if (mobile > 0 && total > 0)
        parts.push(Math.max(1, Math.round(mobile * 100 / total)) + "% mobile");
    parts.push(requests + (requests === 1 ? " request" : " requests"));
    return parts.join(" · ");
}
