const trackingData = {
    impression: false,
    click: false,
    conversion: false,
    timestamp: {},
};

const ad = document.getElementById('ad');

const getDataAttributes = (element) => {
    const data = {};
    for (const attr of element.attributes) {
        if (attr.name.startsWith('data-')) {
            const key = attr.name.slice(5); // remove 'data-' prefix
            data[key] = attr.value;
        }
    }
    return data;
};

const sendTrackingData = (eventType) => {
    const url = new URL("https://your-tracking-endpoint.com/pixel");
    url.searchParams.set("event", eventType);
    url.searchParams.set("ts", Date.now());
    url.searchParams.set("ua", navigator.userAgent);

    // Add all data attributes from the ad element
    const dataAttrs = getDataAttributes(ad);
    for (const [key, value] of Object.entries(dataAttrs)) {
        url.searchParams.set(key, value);
    }

    // Create tracking pixel
    const img = new Image();
    img.src = url.toString();
    document.body.appendChild(img); // optional
};

// Impression tracking
const observer = new IntersectionObserver((entries) => {
    if (entries[0].isIntersecting && !trackingData.impression) {
        trackingData.impression = true;
        trackingData.timestamp.impression = Date.now();
        sendTrackingData('impression');
    }
}, { threshold: 0.5 });

observer.observe(ad);

// Click tracking
ad.addEventListener('click', () => {
    if (!trackingData.click) {
        trackingData.click = true;
        trackingData.timestamp.click = Date.now();
        sendTrackingData('click');
    }
});

// Simulated conversion
document.getElementById('convert').addEventListener('click', () => {
    if (!trackingData.conversion) {
        trackingData.conversion = true;
        trackingData.timestamp.conversion = Date.now();
        sendTrackingData('conversion');
    }
});
