export const criticalPathService = "PlowCriticalPath";
export const criticalPathInactivityMinutes = 13;
export const criticalPathStageTimeoutMs = (criticalPathInactivityMinutes - 1) * 60_000;
