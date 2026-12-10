'use strict';

const { add, subtract, multiply, divide, modulo } = require('./calculator');

/**
 * Formate un résultat de calcul lisible.
 * @param {string} operation
 * @param {number} result
 * @returns {string}
 */
function formatResult(operation, result) {
  return `${operation} = ${result}`;
}

if (require.main === module) {
  console.log(formatResult('2 + 3', add(2, 3)));
  console.log(formatResult('10 - 4', subtract(10, 4)));
  console.log(formatResult('6 * 7', multiply(6, 7)));
  console.log(formatResult('8 / 2', divide(8, 2)));
  console.log(formatResult('8 % 2', modulo(8, 2)));
}

module.exports = { add, subtract, multiply, divide, modulo, formatResult };
