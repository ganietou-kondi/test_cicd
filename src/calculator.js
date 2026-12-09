'use strict';

/**
 * Additionne deux nombres.
 * @param {number} a
 * @param {number} b
 * @returns {number}
 */
function add(a, b) {
  return a + b;
}

/**
 * Soustrait deux nombres.
 * @param {number} a
 * @param {number} b
 * @returns {number}
 */
function subtract(a, b) {
  return a - b;
}

/**
 * Multiplie deux nombres.
 * @param {number} a
 * @param {number} b
 * @returns {number}
 */
function multiply(a, b) {
  return a * b;
}

/**
 * Divise deux nombres. Lève une erreur si le diviseur est zéro.
 * @param {number} a
 * @param {number} b
 * @returns {number}
 */
function divide(a, b) {
  if (b === 0) {
    throw new Error('Division par zéro impossible');
  }
  return a / b;
}


function modulo(a, b) {
  if (b === 0) {
    throw new Error('Division par zéro impossible');
  }
  return a % b;
}

module.exports = { add, subtract, multiply, divide, modulo};
