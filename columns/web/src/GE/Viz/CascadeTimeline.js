// Cascade Timeline Visualization
// Uses minimal D3 modules - NOT the full d3 library

import { select } from 'd3-selection';
import { scaleLinear, scaleBand } from 'd3-scale';
import { axisBottom, axisLeft } from 'd3-axis';
import { line } from 'd3-shape';
import { max } from 'd3-array';

let stepClickCallback = null;

export function createImpl(selector, cascadeData) {
  return function() {
    const container = select(selector);
    container.selectAll('*').remove();

    const width = container.node()?.clientWidth || 600;
    const height = 180;
    const margin = { top: 20, right: 40, bottom: 40, left: 50 };
    const innerWidth = width - margin.left - margin.right;
    const innerHeight = height - margin.top - margin.bottom;

    const svg = container.append('svg')
      .attr('width', width)
      .attr('height', height);

    const g = svg.append('g')
      .attr('transform', `translate(${margin.left},${margin.top})`);

    const steps = cascadeData.steps;
    if (!steps || steps.length === 0) {
      g.append('text')
        .attr('x', innerWidth / 2)
        .attr('y', innerHeight / 2)
        .attr('text-anchor', 'middle')
        .attr('fill', '#999')
        .text('No cascade data - select lines and simulate');
      return;
    }

    // X scale - iteration
    const xScale = scaleBand()
      .domain(steps.map(s => s.round))
      .range([0, innerWidth])
      .padding(0.2);

    // Y scale - load lost
    const maxLoad = max(steps, d => d.cumulativeLoadLostMw) || 1;
    const yScale = scaleLinear()
      .domain([0, maxLoad * 1.1])
      .range([innerHeight, 0]);

    // Secondary Y scale - failed lines count
    const maxFailed = max(steps, d => d.trippedLines.length) || 1;
    const yScaleLines = scaleLinear()
      .domain([0, maxFailed * 1.1])
      .range([innerHeight, 0]);

    // Axes
    g.append('g')
      .attr('transform', `translate(0,${innerHeight})`)
      .call(axisBottom(xScale).tickFormat(d => `Round ${d}`))
      .selectAll('text')
      .attr('font-size', '10px');

    g.append('g')
      .call(axisLeft(yScale).ticks(5))
      .selectAll('text')
      .attr('font-size', '10px');

    // Y axis label
    g.append('text')
      .attr('transform', 'rotate(-90)')
      .attr('x', -innerHeight / 2)
      .attr('y', -40)
      .attr('text-anchor', 'middle')
      .attr('font-size', '11px')
      .attr('fill', '#e41a1c')
      .text('Load Lost (MW)');

    // Secondary Y axis (right side) for failed lines
    g.append('g')
      .attr('transform', `translate(${innerWidth},0)`)
      .call(axisLeft(yScaleLines).ticks(5).tickSize(0))
      .selectAll('text')
      .attr('font-size', '10px')
      .attr('fill', '#377eb8');

    g.append('text')
      .attr('transform', 'rotate(90)')
      .attr('x', innerHeight / 2)
      .attr('y', -innerWidth - 30)
      .attr('text-anchor', 'middle')
      .attr('font-size', '11px')
      .attr('fill', '#377eb8')
      .text('Lines Tripped');

    // Bars for cumulative load lost
    g.selectAll('.bar')
      .data(steps)
      .enter()
      .append('rect')
      .attr('class', 'bar')
      .attr('x', d => xScale(d.round))
      .attr('y', d => yScale(d.cumulativeLoadLostMw))
      .attr('width', xScale.bandwidth())
      .attr('height', d => innerHeight - yScale(d.cumulativeLoadLostMw))
      .attr('fill', '#e41a1c')
      .attr('opacity', 0.7)
      .style('cursor', 'pointer')
      .on('click', function(event, d) {
        if (stepClickCallback) {
          stepClickCallback(d.round)();
        }
      })
      .on('mouseover', function(event, d) {
        select(this).attr('opacity', 1);
        showTooltip(container, event, d);
      })
      .on('mouseout', function() {
        select(this).attr('opacity', 0.7);
        hideTooltip(container);
      });

    // Line for failed line count
    const linePath = line()
      .x(d => xScale(d.round) + xScale.bandwidth() / 2)
      .y(d => yScaleLines(d.trippedLines.length));

    g.append('path')
      .datum(steps)
      .attr('fill', 'none')
      .attr('stroke', '#377eb8')
      .attr('stroke-width', 2)
      .attr('d', linePath);

    // Points on the line
    g.selectAll('.point')
      .data(steps)
      .enter()
      .append('circle')
      .attr('class', 'point')
      .attr('cx', d => xScale(d.round) + xScale.bandwidth() / 2)
      .attr('cy', d => yScaleLines(d.trippedLines.length))
      .attr('r', 4)
      .attr('fill', '#377eb8');

    // Summary text
    const totalLost = cascadeData.totalLoadLostMw;
    const totalLines = cascadeData.totalLinesLost;
    g.append('text')
      .attr('x', innerWidth)
      .attr('y', -5)
      .attr('text-anchor', 'end')
      .attr('font-size', '11px')
      .attr('fill', '#333')
      .text(`Total: ${totalLines} lines, ${totalLost.toFixed(1)} MW lost`);
  };
}

export function clear(selector) {
  return function() {
    select(selector).selectAll('*').remove();
  };
}

export function updateImpl(selector, cascadeData) {
  return function() {
    // For simplicity, recreate the visualization
    createImpl(selector, cascadeData)();
  };
}

export function setStepClickCallbackImpl(callback) {
  return function() {
    stepClickCallback = callback;
  };
}

function showTooltip(container, event, d) {
  let tooltip = container.select('.cascade-tooltip');
  if (tooltip.empty()) {
    tooltip = container.append('div')
      .attr('class', 'cascade-tooltip')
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

  const text = `Round ${d.round}
Lines tripped: ${d.trippedLines.length}
Load shed: ${d.loadShedMw.toFixed(1)} MW
Total lost: ${d.cumulativeLoadLostMw.toFixed(1)} MW
Islanded buses: ${d.islandedBuses.length}`;

  const containerRect = container.node().getBoundingClientRect();
  tooltip
    .style('display', 'block')
    .html(text)
    .style('left', (event.clientX - containerRect.left + 15) + 'px')
    .style('top', (event.clientY - containerRect.top - 10) + 'px');
}

function hideTooltip(container) {
  container.select('.cascade-tooltip').style('display', 'none');
}
