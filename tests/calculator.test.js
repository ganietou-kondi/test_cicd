'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const { add, subtract, multiply, divide, modulo } = require('../src/calculator');
const { formatResult } = require('../src');

test('add additionne deux nombres', () => {
  assert.equal(add(2, 3), 5);
  assert.equal(add(-1, 1), 0);
});

test('subtract soustrait deux nombres', () => {
  assert.equal(subtract(10, 4), 6);
  assert.equal(subtract(0, 5), -5);
});

test('multiply multiplie deux nombres', () => {
  assert.equal(multiply(6, 7), 42);
  assert.equal(multiply(2, 0), 0);
});

test('divide divise deux nombres', () => {
  assert.equal(divide(8, 2), 4);
  assert.equal(divide(1, 4), 0.25);
});

test('divide refuse la division par zéro', () => {
  assert.throws(() => divide(1, 0), /Division par zéro impossible/);
});

test('formatResult formate le résultat', () => {
  assert.equal(formatResult('2 + 3', add(2, 3)), '2 + 3 = 5');
});



test('modulo donne le rest', () => {
  assert.equal(modulo(8, 2), 0);
});



test('formatResult formate le résultat teste ', () => {
  assert.equal(formatResult('3 + 3', add(3, 3)), '3 + 3 = 6');
});