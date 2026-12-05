import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { Contract, FetchRequest, JsonRpcProvider, getAddress } from 'ethers';

const root = new URL('../', import.meta.url);

async function readJson(path) {
  return JSON.parse((await readFile(path, 'utf8')).replace(/^\uFEFF/, ''));
}

export function readMetadata() {
  return readJson(new URL('data/example.json', root));
}

export async function connectLocal() {
  const deploymentFile = process.env.FUELTRACE_DEPLOYMENT;
  const deployment = await readJson(deploymentFile
    ? resolve(deploymentFile)
    : new URL('deployments/local.json', root));
  const rpc = new URL(deployment.rpcUrl);
  if (rpc.protocol !== 'http:' || !['127.0.0.1', 'localhost', '[::1]'].includes(rpc.hostname)
    || rpc.username || rpc.password) {
    throw new Error('RPC должен указывать на локальный HTTP-узел Anvil.');
  }
  for (const [field, minimum] of [['chainId', 1], ['deploymentBlock', 0]]) {
    if (!Number.isSafeInteger(deployment[field]) || deployment[field] < minimum) {
      throw new Error(`Некорректное поле развёртывания ${field}.`);
    }
  }

  const [participants, trace] = await Promise.all(['ParticipantRegistry', 'FuelTraceRegistry']
    .map(name => readJson(new URL(`out/${name}.sol/${name}.json`, root))));
  const request = new FetchRequest(rpc.href);
  request.timeout = 4_000;
  const getUrl = request.getUrlFunc;
  request.getUrlFunc = async (target, signal) => {
    const response = await getUrl(target, signal);
    if (response.statusCode >= 300 && response.statusCode < 400) {
      throw new Error('Локальный RPC перенаправил запрос.');
    }
    return response;
  };
  const provider = new JsonRpcProvider(request, deployment.chainId, { cacheTimeout: -1 });
  try {
    const chain = {
      provider,
      deployment,
      participants: new Contract(getAddress(deployment.participantRegistry), participants.abi, provider),
      trace: new Contract(getAddress(deployment.fuelTraceRegistry), trace.abi, provider),
    };
    await readHead(chain);
    return chain;
  } catch (error) {
    provider.destroy();
    throw error;
  }
}

export async function readHead({ provider, deployment, trace, participants }) {
  const [chainId, client] = await Promise.all([
    provider.send('eth_chainId', []),
    provider.send('web3_clientVersion', []),
  ]);
  if (BigInt(chainId) !== BigInt(deployment.chainId)) throw new Error('ID сети Anvil не совпадает.');
  if (!/^anvil\//i.test(client)) throw new Error('RPC не принадлежит Anvil.');

  const block = await provider.getBlock('latest');
  if (block.number < deployment.deploymentBlock) throw new Error('Разверните реестры в текущем Anvil.');
  const [participantCode, traceCode] = await Promise.all([
    provider.getCode(participants.target, block.number),
    provider.getCode(trace.target, block.number),
  ]);
  if (participantCode === '0x' || traceCode === '0x') throw new Error('По адресам развёртывания нет реестров.');
  if (await trace.participantRegistry({ blockTag: block.number }) !== participants.target) {
    throw new Error('Реестр FuelTrace ссылается на другой реестр участников.');
  }
  return block;
}
