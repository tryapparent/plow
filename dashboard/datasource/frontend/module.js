System.register(['@grafana/data', '@grafana/runtime'], function (exports) {
  let DataSourcePlugin;
  let DataSourceWithBackend;
  let getTemplateSrv;
  let getBackendSrv;

  return {
    setters: [
      (module) => { DataSourcePlugin = module.DataSourcePlugin; },
      (module) => {
        DataSourceWithBackend = module.DataSourceWithBackend;
        getTemplateSrv = module.getTemplateSrv;
        getBackendSrv = module.getBackendSrv;
      },
    ],
    execute() {
      class DataSource extends DataSourceWithBackend {
        async metricFindQuery(query, options) {
          const empty = (text) => [{ text, value: '{ span.plow.unavailable = true }' }];
          const threadId = getTemplateSrv().replace(query, options?.scopedVars);
          if (!threadId || threadId === '$thread' || !options?.range) {
            return empty('Open a thread from Overview, or enter its thread key.');
          }
          const { from, to } = options.range;
          try {
            const result = await getBackendSrv().post('/api/ds/query', {
              from: String(from.valueOf()),
              to: String(to.valueOf()),
              queries: [{ refId: 'ThreadTrace', datasource: { uid: this.uid, type: this.type }, view: 'threadTrace', threadId }],
            }, { showErrorAlert: false });
            const trace = result.results.ThreadTrace;
            if (trace.error) return empty(trace.error);
            const [ids, coverage] = trace.frames[0].data.values;
            return [{ text: coverage[0], value: ids[0] }];
          } catch (error) {
            const detail = error.data?.results?.ThreadTrace?.error;
            return empty(detail || 'The thread trace could not be loaded. Refresh to retry.');
          }
        }
      }

      exports('plugin', new DataSourcePlugin(DataSource));
    },
  };
});
