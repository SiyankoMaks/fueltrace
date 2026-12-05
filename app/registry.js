import { decodeBytes32String as text, encodeBytes32String, ZeroHash } from 'ethers';
import { readHead } from '../script/local-chain.js';

const saleStates = ['unpublished', 'available', 'expired', 'withdrawn'];

export function passportMetadata(data, batchId, passportId) {
  const metadata = data.passports.find(entry => entry.batchId === batchId);
  if (!metadata) return { status: 'MissingMetadata' };
  if (metadata.passportId !== passportId || metadata.pdfPath !== `passports/${passportId}.pdf`) {
    return { status: 'MetadataMismatch' };
  }
  return { metadata };
}

function displayEvent({ name, args }, txHash) {
  const event = { type: name, signer: args.signer, txHash };
  switch (name) {
    case 'BatchRegistered':
      return { ...event, timestamp: Number(args.registeredAt), passportId: text(args.passportId) };
    case 'DeliveryDispatched':
      return { ...event, timestamp: Number(args.dispatchedAt) };
    case 'UnloadRecorded':
      return { ...event, timestamp: Number(args.recordedAt), occurredAt: Number(args.occurredAt), unloadId: text(args.unloadId) };
    case 'DeliveryAccepted':
      return { ...event, timestamp: Number(args.acceptedAt), tankId: text(args.tankId) };
    case 'SaleUpdated':
      return { ...event, timestamp: Number(args.updatedAt), tankId: text(args.tankId), forSale: args.forSale };
  }
}

function addToGroup(groups, key, value) {
  if (!groups.has(key)) groups.set(key, []);
  groups.get(key).push(value);
}

export async function readSnapshot(chain, data) {
  const { trace, provider, deployment } = chain;
  const block = await readHead(chain);
  const logs = await provider.getLogs({ address: trace.target, fromBlock: deployment.deploymentBlock, toBlock: block.number });
  logs.sort((left, right) => left.blockNumber - right.blockNumber || left.index - right.index);

  const registrations = new Map();
  const deliveries = new Map();
  const histories = new Map();
  const tanks = new Map();
  const acceptedTanks = new Map();
  for (const log of logs) {
    const parsed = trace.interface.parseLog(log);
    if (!parsed) continue;
    const { name, args } = parsed;
    const event = displayEvent(parsed, log.transactionHash);
    if (name === 'BatchRegistered') {
      registrations.set(args.batchId, { args, event });
    } else if (name === 'SaleUpdated') {
      tanks.set(`${args.stationId}/${args.tankId}`, [args.stationId, args.tankId]);
      for (const deliveryId of args.deliveryIds) addToGroup(histories, deliveryId, event);
    } else {
      if (name === 'DeliveryDispatched') deliveries.set(args.deliveryId, args);
      if (name === 'DeliveryAccepted') acceptedTanks.set(args.deliveryId, text(args.tankId));
      addToGroup(histories, args.deliveryId, event);
    }
  }

  function offer(stationId, tankId, grade, status, deliveryIds, updatedAt = null, expiresAt = null) {
    const batches = new Map();
    for (const deliveryId of deliveryIds) {
      const dispatch = deliveries.get(deliveryId);
      const { args, event } = registrations.get(dispatch.batchId);
      const batchId = text(args.batchId);
      const passportId = text(args.passportId);
      if (!batches.has(batchId)) {
        const { metadata, status: metadataStatus } = passportMetadata(data, batchId, passportId);
        batches.set(batchId, {
          batchId, passportId, sha256: args.sha256, metadataStatus,
          passport: metadata && {
            number: metadata.number, issuedOn: metadata.issuedOn,
            manufacturer: metadata.manufacturer, tests: metadata.tests,
            hasScenario: batchId === data.passportCheck.batchId,
          },
          deliveries: [],
        });
      }
      batches.get(batchId).deliveries.push({
        deliveryId: text(deliveryId), stationId, tankId: acceptedTanks.get(deliveryId),
        carrierId: text(dispatch.carrierId), truckId: text(dispatch.truckId),
        compartmentId: text(dispatch.compartmentId), hoseId: text(dispatch.hoseId),
        history: [event, ...histories.get(deliveryId)],
      });
    }
    return { tankId, grade, status, updatedAt, expiresAt, batches: [...batches.values()] };
  }

  const byStation = new Map();
  const listed = new Set();
  const sales = await Promise.all([...tanks.values()].map(keys => trace.getSale(...keys, { blockTag: block.number })));
  for (const [sale, state] of sales) {
    const stationId = text(sale.stationId);
    addToGroup(byStation, stationId, offer(stationId, text(sale.tankId), text(sale.grade), saleStates[Number(state)],
      sale.deliveryIds, Number(sale.updatedAt), Number(sale.expiresAt) || null));
    for (const deliveryId of sale.deliveryIds) listed.add(deliveryId);
  }

  const unlisted = new Map();
  for (const [deliveryId, dispatch] of deliveries) {
    if (listed.has(deliveryId)) continue;
    const stationId = text(dispatch.stationId);
    const tankId = acceptedTanks.get(deliveryId) ?? null;
    const grade = text(registrations.get(dispatch.batchId).args.grade);
    addToGroup(unlisted, JSON.stringify([stationId, tankId, grade]), deliveryId);
  }
  for (const [key, deliveryIds] of unlisted) {
    const [stationId, tankId, grade] = JSON.parse(key);
    addToGroup(byStation, stationId, offer(stationId, tankId, grade, 'unpublished', deliveryIds));
  }

  const stations = [...byStation].map(([stationId, offers]) => ({
    stationId, offers,
    name: data.participants.find(participant => participant.participantId === stationId)?.name ?? stationId,
    address: data.stations.find(station => station.stationId === stationId)?.postalAddress ?? 'Адрес не указан',
  }));
  stations.sort((left, right) => left.stationId.localeCompare(right.stationId));
  return { chainId: deployment.chainId, block: block.number, timestamp: block.timestamp, stations };
}

export async function findPassport(chain, data, batchId) {
  const block = await readHead(chain);
  const batch = await chain.trace.getBatch(encodeBytes32String(batchId), { blockTag: block.number });
  if (batch.id === ZeroHash) return { status: 'UnknownBatch' };
  return { ...passportMetadata(data, batchId, text(batch.passportId)), sha256: batch.sha256 };
}
