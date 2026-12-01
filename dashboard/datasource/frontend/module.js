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
          const [threadId, selection] = getTemplateSrv().replace(query, options?.scopedVars).split('\n');
          if (!threadId || threadId === '$thread' || !options?.range) {
            return empty('Select a thread by title or open one from Overview.');
          }
          const { from, to } = options.range;
          const separator = selection?.lastIndexOf('|') ?? -1;
          const runKey = separator > 0 && selection.slice(0, separator) === threadId
            ? selection.slice(separator + 1) : undefined;
          try {
            const result = await getBackendSrv().post('/api/ds/query', {
              from: String(from.valueOf()),
              to: String(to.valueOf()),
              queries: [{ refId: 'ThreadTrace', datasource: { uid: this.uid, type: this.type }, view: 'threadTrace', threadId, runKey }],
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
