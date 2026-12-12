// @ts-check

/**
 * @type {import('@docusaurus/plugin-content-docs').SidebarsConfig}
 */
const sidebars = {
  docsSidebar: [
    'index',
    'why-ureport',
    'glossary',
    {
      type: 'category',
      label: 'Core',
      collapsible: false,
      items: [
        'installation',
        'getting-started',
        'junit-import',
        'test-analysis',
        'failure-lifecycle',
        'assignment',
        'insights',
        'dashboards',
        'quarantine',
        'ai-analysis',
        'administration',
        'troubleshooting',
      ],
    },
    {
      type: 'category',
      label: 'Plugins',
      collapsible: false,
      items: [
        'auto-heal',
        'auto-heal-examples',
        'auto-triage',
        'notifications',
      ],
    },
    {
      type: 'category',
      label: 'Agent',
      collapsible: false,
      items: [
        'ureport-agent',
      ],
    },
  ],
};

export default sidebars;
