// Network Graph visualization for Power Grid
// Uses minimal D3 modules - NOT the full d3 library

// Import only the specific D3 modules needed
import { select } from 'd3-selection';
import { scaleLinear, scaleSequential } from 'd3-scale';
import { interpolateRdYlGn } from 'd3-scale-chromatic';
import { zoom } from 'd3-zoom';
import { drag } from 'd3-drag';
import { forceSimulation, forceLink, forceManyBody, forceCenter, forceCollide } from 'd3-force';

// Module state
let simulation = null;
let lineClickCallback = null;
let selectedLines = [];
let currentHighlightBuses = [];
let currentHighlightLines = [];

// Color scales
const voltageColor = scaleSequential(interpolateRdYlGn).domain([0.9, 1.1]);
// Custom loading color: steel blue (low) -> orange -> red (high/overloaded)
const loadingColor = scaleLinear()
  .domain([0, 50, 100])
  .range(['#4682b4', '#ffa500', '#dc143c']);

// A branch or bus inside an island with no source carries no result: the API
// flags it (`energised`), and it is drawn grey rather than given a colour.
const DEAD = '#bdbdbd';
const lineStroke = d => (d.inService && d.energised) ? loadingColor(d.loadingPercent) : DEAD;
const busFill = d => d.energised ? voltageColor(d.voltagePu) : DEAD;

const busTypeColor = {
  'slack': '#e41a1c',    // Red - slack/reference bus
  'pv': '#377eb8',       // Blue - generator bus
  'pq': '#4daf4a'        // Green - load bus
};

// Store references for updates
let nodesG = null;
let linksG = null;
let currentNodes = [];
let currentLinks = [];

export function createImpl(selector, network, config) {
  return function() {
    const container = select(selector);
    container.selectAll('*').remove();

    const { width, height, nodeRadius, margin } = config;
    const innerWidth = width - margin.left - margin.right;
    const innerHeight = height - margin.top - margin.bottom;

    // Create SVG
    const svg = container.append('svg')
      .attr('width', width)
      .attr('height', height)
      .attr('class', 'network-graph');

    // Add zoom behavior
    const g = svg.append('g')
      .attr('transform', `translate(${margin.left},${margin.top})`);

    const zoomBehavior = zoom()
      .scaleExtent([0.2, 4])
      .on('zoom', (event) => {
        g.attr('transform', event.transform);
      });

    svg.call(zoomBehavior);

    // Background
    g.append('rect')
      .attr('width', innerWidth)
      .attr('height', innerHeight)
      .attr('fill', 'rgba(0,0,0,0.02)')
      .attr('rx', 4);

    // Groups for links and nodes (links below nodes)
    linksG = g.append('g').attr('class', 'links');
    nodesG = g.append('g').attr('class', 'nodes');

    // Prepare node data
    currentNodes = network.buses.map(bus => ({
      ...bus,
      x: bus.x + innerWidth / 2,
      y: bus.y + innerHeight / 2
    }));

    // Prepare link data
    currentLinks = network.lines.map(line => ({
      ...line,
      source: line.fromBus,
      target: line.toBus
    }));

    // Create force simulation
    simulation = forceSimulation(currentNodes)
      .force('link', forceLink(currentLinks)
        .id(d => d.id)
        .distance(60))
      .force('charge', forceManyBody().strength(-150))
      .force('center', forceCenter(innerWidth / 2, innerHeight / 2))
      .force('collision', forceCollide().radius(nodeRadius * 2));

    // Draw links
    const link = linksG.selectAll('line')
      .data(currentLinks)
      .enter()
      .append('line')
      .attr('class', 'link')
      .attr('data-line-id', d => d.id)
      .attr('stroke', lineStroke)
      .attr('stroke-width', d => d.inService ? 3 : 1)
      .attr('stroke-dasharray', d => d.inService ? null : '5,5')
      .attr('opacity', d => d.inService ? 0.8 : 0.3)
      .style('cursor', 'pointer')
      .on('click', function(event, d) {
        toggleLineSelection(d.id);
        if (lineClickCallback) {
          lineClickCallback(d.id)();
        }
      })
      .on('mouseover', function(event, d) {
        select(this).attr('stroke-width', 5);
        showTooltip(container, event, `Line ${d.id}: ${d.loadingPercent.toFixed(1)}% loading`);
      })
      .on('mouseout', function() {
        select(this).attr('stroke-width', selectedLines.includes(this.__data__.id) ? 5 : 3);
        hideTooltip(container);
      });

    // Draw nodes
    const node = nodesG.selectAll('g')
      .data(currentNodes)
      .enter()
      .append('g')
      .attr('class', 'node')
      .attr('data-bus-id', d => d.id)
      .call(drag()
        .on('start', dragstarted)
        .on('drag', dragged)
        .on('end', dragended));

    // Bus circles
    node.append('circle')
      .attr('r', d => d.hasGenerator ? nodeRadius * 1.5 : nodeRadius)
      .attr('fill', busFill)
      .attr('stroke', d => busTypeColor[d.busType] || '#999')
      .attr('stroke-width', 2);

    // Generator symbol
    node.filter(d => d.hasGenerator)
      .append('text')
      .attr('text-anchor', 'middle')
      .attr('dy', '0.35em')
      .attr('font-size', '10px')
      .attr('font-weight', 'bold')
      .attr('fill', 'white')
      .text('G');

    // Bus labels
    node.append('text')
      .attr('dx', nodeRadius + 4)
      .attr('dy', '0.35em')
      .attr('font-size', '10px')
      .attr('fill', '#333')
      .text(d => d.name);

    // Tooltip events for nodes
    node.on('mouseover', function(event, d) {
      showTooltip(container, event,
        `${d.name}\nType: ${d.busType}\nVoltage: ${d.voltagePu.toFixed(3)} pu\nLoad: ${d.loadMw.toFixed(1)} MW`);
    })
    .on('mouseout', () => hideTooltip(container));

    // Update positions on tick
    simulation.on('tick', () => {
      link
        .attr('x1', d => d.source.x)
        .attr('y1', d => d.source.y)
        .attr('x2', d => d.target.x)
        .attr('y2', d => d.target.y);

      node.attr('transform', d => `translate(${d.x},${d.y})`);
    });

    // Drag functions
    function dragstarted(event, d) {
      if (!event.active) simulation.alphaTarget(0.3).restart();
      d.fx = d.x;
      d.fy = d.y;
    }

    function dragged(event, d) {
      d.fx = event.x;
      d.fy = event.y;
    }

    function dragended(event, d) {
      if (!event.active) simulation.alphaTarget(0);
      d.fx = null;
      d.fy = null;
    }

    // Add legend
    addLegend(svg, width, margin);
  };
}

// A new solve of the same network. The drawn elements keep their data objects,
// which the simulation owns (positions, and the links' resolved endpoints), and
// take the new results into them. Rebinding the API's records instead would
// replace each link's `source` and `target` objects and stop the layout.
export function updateImpl(selector, network) {
  return function() {
    if (!linksG || !nodesG) return;

    const lines = new Map(network.lines.map(l => [l.id, l]));
    const buses = new Map(network.buses.map(b => [b.id, b]));

    linksG.selectAll('line')
      .each(d => { Object.assign(d, lines.get(d.id)); })
      .attr('stroke', d => selectedLines.includes(d.id) ? '#ff0000' : lineStroke(d))
      .attr('stroke-dasharray', d => d.inService ? null : '5,5')
      .attr('opacity', d => d.inService ? 0.8 : 0.3);

    nodesG.selectAll('.node')
      .each(d => {
        const { x, y, ...results } = buses.get(d.id);
        Object.assign(d, results);
      })
      .select('circle')
      .attr('fill', busFill);
  };
}

export function updateBusHighlight(busIds) {
  return function() {
    currentHighlightBuses = busIds;
    if (!nodesG) return;

    const busIdSet = new Set(busIds);
    nodesG.selectAll('.node')
      .classed('highlighted', d => busIdSet.has(d.id))
      .classed('dimmed', d => busIds.length > 0 && !busIdSet.has(d.id))
      .select('circle')
      .attr('opacity', d => {
        if (busIds.length === 0) return 1;
        return busIdSet.has(d.id) ? 1 : 0.2;
      });
  };
}

export function updateLineHighlight(lineIds) {
  return function() {
    currentHighlightLines = lineIds;
    if (!linksG) return;

    const lineIdSet = new Set(lineIds);
    linksG.selectAll('line')
      .classed('highlighted', d => lineIdSet.has(d.id))
      .classed('dimmed', d => lineIds.length > 0 && !lineIdSet.has(d.id))
      .attr('stroke-width', d => lineIdSet.has(d.id) ? 5 : 3)
      .attr('opacity', d => {
        if (lineIds.length === 0) return 0.8;
        return lineIdSet.has(d.id) ? 1 : 0.2;
      });
  };
}

export function clearHighlight() {
  return function() {
    currentHighlightBuses = [];
    currentHighlightLines = [];

    if (nodesG) {
      nodesG.selectAll('.node')
        .classed('highlighted', false)
        .classed('dimmed', false)
        .select('circle')
        .attr('opacity', 1);
    }

    if (linksG) {
      linksG.selectAll('line')
        .classed('highlighted', false)
        .classed('dimmed', false)
        .attr('stroke-width', 3)
        .attr('opacity', 0.8);
    }
  };
}

export function setLineClickCallbackImpl(callback) {
  return function() {
    lineClickCallback = callback;
  };
}

export function getSelectedLines() {
  return function() {
    return selectedLines;
  };
}

// Clear all selected lines (for cascade simulation)
export function clearSelection() {
  return function() {
    selectedLines = [];

    // Update visual - reset all lines to non-selected state
    if (linksG) {
      linksG.selectAll('line')
        .classed('selected-for-cascade', false)
        .attr('stroke', lineStroke)
        .attr('stroke-width', 3);
    }
  };
}

// Internal: toggle line selection for cascade simulation
function toggleLineSelection(lineId) {
  const idx = selectedLines.indexOf(lineId);
  if (idx >= 0) {
    selectedLines.splice(idx, 1);
  } else {
    selectedLines.push(lineId);
  }

  // Update visual
  if (linksG) {
    const selectedSet = new Set(selectedLines);
    linksG.selectAll('line')
      .classed('selected-for-cascade', d => selectedSet.has(d.id))
      .attr('stroke', d => selectedSet.has(d.id) ? '#ff0000' : lineStroke(d))
      .attr('stroke-width', d => selectedSet.has(d.id) ? 5 : 3);
  }
}

// Tooltip helpers
function showTooltip(container, event, text) {
  let tooltip = container.select('.network-tooltip');
  if (tooltip.empty()) {
    tooltip = container.append('div')
      .attr('class', 'network-tooltip')
      .style('position', 'absolute')
      .style('background', 'rgba(0,0,0,0.85)')
      .style('color', 'white')
      .style('padding', '8px 12px')
      .style('border-radius', '4px')
      .style('font-size', '12px')
      .style('pointer-events', 'none')
      .style('white-space', 'pre-line')
      .style('z-index', '1000');
  }

  const containerRect = container.node().getBoundingClientRect();
  tooltip
    .style('display', 'block')
    .html(text)
    .style('left', (event.clientX - containerRect.left + 15) + 'px')
    .style('top', (event.clientY - containerRect.top - 10) + 'px');
}

function hideTooltip(container) {
  container.select('.network-tooltip').style('display', 'none');
}

// Legend
function addLegend(svg, width, margin) {
  const legend = svg.append('g')
    .attr('transform', `translate(${width - 130}, ${margin.top})`);

  // Voltage legend
  legend.append('text')
    .attr('font-weight', 'bold')
    .attr('font-size', '11px')
    .text('Voltage (pu)');

  const voltageGradient = legend.append('defs')
    .append('linearGradient')
    .attr('id', 'voltage-gradient-ge');

  voltageGradient.append('stop')
    .attr('offset', '0%')
    .attr('stop-color', voltageColor(0.9));
  voltageGradient.append('stop')
    .attr('offset', '100%')
    .attr('stop-color', voltageColor(1.1));

  legend.append('rect')
    .attr('y', 8)
    .attr('width', 80)
    .attr('height', 8)
    .attr('fill', 'url(#voltage-gradient-ge)');

  legend.append('text').attr('x', 0).attr('y', 28).attr('font-size', '9px').text('0.9');
  legend.append('text').attr('x', 68).attr('y', 28).attr('font-size', '9px').text('1.1');

  // Loading legend
  legend.append('text')
    .attr('y', 48)
    .attr('font-weight', 'bold')
    .attr('font-size', '11px')
    .text('Line Loading (%)');

  const loadingGradient = legend.append('defs')
    .append('linearGradient')
    .attr('id', 'loading-gradient-ge');

  loadingGradient.append('stop')
    .attr('offset', '0%')
    .attr('stop-color', loadingColor(0));
  loadingGradient.append('stop')
    .attr('offset', '100%')
    .attr('stop-color', loadingColor(100));

  legend.append('rect')
    .attr('y', 56)
    .attr('width', 80)
    .attr('height', 8)
    .attr('fill', 'url(#loading-gradient-ge)');

  legend.append('text').attr('x', 0).attr('y', 76).attr('font-size', '9px').text('0%');
  legend.append('text').attr('x', 60).attr('y', 76).attr('font-size', '9px').text('100%');

  // Bus type legend
  legend.append('text')
    .attr('y', 96)
    .attr('font-weight', 'bold')
    .attr('font-size', '11px')
    .text('Bus Type');

  const types = [
    { label: 'Slack', color: busTypeColor.slack },
    { label: 'Generator', color: busTypeColor.pv },
    { label: 'Load', color: busTypeColor.pq }
  ];

  types.forEach((t, i) => {
    legend.append('circle')
      .attr('cx', 6)
      .attr('cy', 108 + i * 14)
      .attr('r', 5)
      .attr('fill', 'white')
      .attr('stroke', t.color)
      .attr('stroke-width', 2);

    legend.append('text')
      .attr('x', 16)
      .attr('y', 112 + i * 14)
      .attr('font-size', '9px')
      .text(t.label);
  });
}
