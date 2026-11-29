System.register(['react', '@grafana/data', '@grafana/runtime', '@grafana/ui'], function (exports) {
  let React;
  let DataSourcePlugin;
  let DataSourceWithBackend;
  let getTemplateSrv;
  let getBackendSrv;
  let InlineField;
  let Input;

  function QueryEditor({ query, onChange, onRunQuery }) {
    const inputId = React.useId();
    if (query.view === 'fileReads') return React.createElement('span', null, 'Most-read files');
    if (query.activityView) return React.createElement('span', null, 'Activity · ' + query.activityView);
    return React.createElement(
      InlineField,
      { label: 'Run ID', htmlFor: inputId, grow: true, required: true },
      React.createElement(Input, {
        id: inputId,
        value: query.runId ?? '',
        maxLength: 128,
        required: true,
        onChange: (event) => onChange({ ...query, runId: event.currentTarget.value }),
        onKeyDown: (event) => {
          if (event.key === 'Enter' && !event.nativeEvent.isComposing) {
            event.preventDefault();
            onRunQuery();
          }
        },
      })
    );
  }

  return {
    setters: [
      (module) => { React = module; },
      (module) => { DataSourcePlugin = module.DataSourcePlugin; },
      (module) => {
        DataSourceWithBackend = module.DataSourceWithBackend;
        getTemplateSrv = module.getTemplateSrv;
        getBackendSrv = module.getBackendSrv;
      },
      (module) => {
        InlineField = module.InlineField;
        Input = module.Input;
      },
    ],
    execute() {
      class DataSource extends DataSourceWithBackend {
        async metricFindQuery(query, options) {
          const empty = (text) => [{ text, value: '{ span.plow.unavailable = true }' }];
          const threadId = getTemplateSrv().replace(query, options?.scopedVars);
          if (!threadId || threadId === '$thread' || !options?.range) {
            return empty('Open a thread from Overview or Activity, or enter its thread key.');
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

        applyTemplateVariables(query, scopedVars) {
          if (query.view === 'fileReads') return query;
          const template = getTemplateSrv();
          if (query.activityView) return {
            ...query,
            range: template.replace(query.range ?? '', scopedVars),
            operation: template.replace(query.operation ?? '', scopedVars),
          };
          return { ...query, runId: template.replace(query.runId ?? '', scopedVars), history: template.replace(query.history ?? '', scopedVars) };
        }
      }

      exports('plugin', new DataSourcePlugin(DataSource).setQueryEditor(QueryEditor));
    },
  };
});
