import React, { useEffect, useState } from 'react';
import { Power, ShieldCheck, ShieldOff } from 'lucide-react';

interface ElectricConnectButtonProps {
  isConnected: boolean;
  isConnecting: boolean;
  isSuspended?: boolean;
  onClick: () => void;
  isBlue: boolean;
  modeLabel?: string;
}

/**
 * Bouton de connexion VPN fidèle au modèle de référence :
 * - 4 anneaux fins concentriques bleu-cyan sur fond bleu nuit profond (#0E1736)
 * - Arcs cyan lumineux épais qui tournent fluidement lors de la connexion / session active
 * - Icône Power cyan électrique + libellé "Connect" centré
 * - État connecté : Émeraude lumineux (#10B981 / #34D399)
 * - État suspendu : Rouge (#EF4444)
 */
export const ElectricConnectButton: React.FC<ElectricConnectButtonProps> = ({
  isConnected,
  isConnecting,
  isSuspended = false,
  onClick,
  modeLabel = '',
}) => {
  const [burstKey, setBurstKey] = useState(0);
  const [prevConnected, setPrevConnected] = useState(isConnected);

  useEffect(() => {
    if (isConnected && !prevConnected) {
      setBurstKey((k) => k + 1);
    }
    setPrevConnected(isConnected);
  }, [isConnected, prevConnected]);

  const accentColor = isSuspended
    ? '#EF4444'
    : isConnected
    ? '#10B981'
    : '#00C2FF';

  const accentSoft = isSuspended
    ? 'rgba(239, 68, 68, 0.24)'
    : isConnected
    ? 'rgba(16, 185, 129, 0.28)'
    : 'rgba(0, 194, 255, 0.26)';

  const ringBase = isSuspended
    ? 'rgba(239, 68, 68, 0.22)'
    : isConnected
    ? 'rgba(16, 185, 129, 0.24)'
    : 'rgba(0, 188, 245, 0.24)';

  const ringMid = isSuspended
    ? 'rgba(239, 68, 68, 0.34)'
    : isConnected
    ? 'rgba(52, 211, 153, 0.36)'
    : 'rgba(0, 188, 245, 0.36)';

  return (
    <div className="flex flex-col items-center justify-center w-full select-none">
      <button
        type="button"
        onClick={onClick}
        aria-label={
          isSuspended
            ? 'Accès VPN suspendu'
            : isConnected
            ? 'Déconnecter le VPN'
            : isConnecting
            ? 'Connexion VPN en cours'
            : 'Connecter le VPN'
        }
        className="group relative flex items-center justify-center w-[248px] h-[248px] sm:w-[272px] sm:h-[272px] rounded-full cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#00C2FF]/80 transition-transform duration-200 active:scale-[0.96]"
      >
        {/* Halo ambiant doux */}
        <div
          aria-hidden="true"
          className={`absolute inset-0 rounded-full pointer-events-none transition-all duration-500 ${
            isConnected ? 'opacity-100 animate-electric-corona' : isConnecting ? 'opacity-90' : 'opacity-70'
          }`}
          style={{
            background: `radial-gradient(circle, ${accentSoft} 0%, rgba(0,0,0,0) 68%)`,
          }}
        />

        {/* Ondes d'expansion quand protégé */}
        {isConnected && (
          <>
            <span
              aria-hidden="true"
              className="absolute inset-4 rounded-full border border-emerald-400/50 pointer-events-none animate-electric-wave"
            />
            <span
              aria-hidden="true"
              className="absolute inset-4 rounded-full border border-emerald-400/30 pointer-events-none animate-electric-wave-delay"
            />
          </>
        )}

        {/* Onde de choc instantanée à la connexion */}
        {isConnected && burstKey > 0 && (
          <span
            key={burstKey}
            aria-hidden="true"
            className="absolute inset-2 rounded-full border-2 border-emerald-300/80 pointer-events-none animate-transform-burst"
          />
        )}

        {/* Anneaux concentriques fixes (style exactement comme le modèle) */}
        <svg
          viewBox="0 0 280 280"
          className="absolute inset-0 w-full h-full pointer-events-none"
          aria-hidden="true"
        >
          {/* 1er anneau extérieur fin */}
          <circle
            cx="140"
            cy="140"
            r="128"
            fill="none"
            stroke={ringBase}
            strokeWidth="1.6"
          />
          {/* 2e anneau */}
          <circle
            cx="140"
            cy="140"
            r="109"
            fill="none"
            stroke={ringMid}
            strokeWidth="1.6"
          />
          {/* 3e anneau */}
          <circle
            cx="140"
            cy="140"
            r="92"
            fill="none"
            stroke={ringBase}
            strokeWidth="1.5"
          />
          {/* 4e anneau proche du noyau */}
          <circle
            cx="140"
            cy="140"
            r="78"
            fill="none"
            stroke={ringMid}
            strokeWidth="1.4"
          />
        </svg>

        {/* Arc cyan épais extérieur rotatif (exactement comme la capture) */}
        <svg
          viewBox="0 0 280 280"
          className={`absolute inset-0 w-full h-full pointer-events-none ${
            isConnecting
              ? 'animate-electric-spin-fast'
              : isConnected
              ? 'animate-electric-spin'
              : ''
          }`}
          aria-hidden="true"
        >
          {/* Grand arc brillant en bas à droite */}
          <circle
            cx="140"
            cy="140"
            r="109"
            fill="none"
            stroke={accentColor}
            strokeWidth="5.2"
            strokeLinecap="round"
            strokeDasharray="205 480"
            strokeDashoffset="-15"
            style={{
              filter: `drop-shadow(0 0 6px ${accentSoft})`,
            }}
          />
          {/* Petit arc secondaire sur le côté gauche */}
          <circle
            cx="140"
            cy="140"
            r="92"
            fill="none"
            stroke={accentColor}
            strokeWidth="3.2"
            strokeLinecap="round"
            strokeDasharray="34 550"
            strokeDashoffset="-295"
            opacity="0.72"
          />
        </svg>

        {/* Arc intérieur subtil rotatif inverse lors de l'activité */}
        {(isConnected || isConnecting) && (
          <svg
            viewBox="0 0 280 280"
            className="absolute inset-0 w-full h-full pointer-events-none animate-electric-spin-reverse"
            aria-hidden="true"
          >
            <circle
              cx="140"
              cy="140"
              r="78"
              fill="none"
              stroke={isConnected ? '#34D399' : '#38BDF8'}
              strokeWidth="2.4"
              strokeLinecap="round"
              strokeDasharray="72 420"
              opacity="0.85"
            />
          </svg>
        )}

        {/* Cœur circulaire bleu nuit profond */}
        <div
          className={`relative z-10 flex flex-col items-center justify-center w-[124px] h-[124px] sm:w-[136px] sm:h-[136px] rounded-full transition-all duration-300 ${
            isSuspended
              ? 'bg-[#2A1220] border border-red-400/50 shadow-[0_12px_34px_rgba(239,68,68,0.28)]'
              : isConnected
              ? 'bg-[#0B232B] border border-emerald-400/50 shadow-[0_12px_36px_rgba(16,185,129,0.34),inset_0_1px_1px_rgba(255,255,255,0.08)]'
              : isConnecting
              ? 'bg-[#0E1E3C] border border-[#00C2FF]/60 shadow-[0_12px_34px_rgba(0,194,255,0.30)]'
              : 'bg-[#101836] border border-[#1B2B4E] shadow-[0_14px_38px_rgba(0,0,0,0.45),inset_0_1px_1px_rgba(255,255,255,0.06)] group-hover:bg-[#131E42]'
          }`}
        >
          <div className="flex items-center justify-center transition-transform duration-200 group-hover:scale-105">
            {isSuspended ? (
              <ShieldOff size={50} strokeWidth={2.2} className="text-red-400" />
            ) : isConnected ? (
              <ShieldCheck size={50} strokeWidth={2.2} className="text-emerald-400" />
            ) : (
              <Power
                size={52}
                strokeWidth={2.5}
                className={
                  isConnecting
                    ? 'text-[#38D6FF] animate-pulse'
                    : 'text-[#00BFFF]'
                }
                style={{
                  filter: 'drop-shadow(0 0 8px rgba(0, 191, 255, 0.45))',
                }}
              />
            )}
          </div>

          {/* Label juste en dessous du noyau, fidèle au modèle ("Connect" chevauchant le bas du cercle) */}
          <span
            className="absolute -bottom-3 px-2.5 text-[15px] sm:text-[16px] font-bold tracking-tight text-white whitespace-nowrap"
            style={{
              textShadow: '0 2px 10px rgba(0,0,0,0.55)',
            }}
          >
            {isSuspended
              ? 'Suspendu'
              : isConnected
              ? 'Connected'
              : isConnecting
              ? 'Connecting'
              : 'Connect'}
          </span>

          {modeLabel && (
            <span className="mt-1 text-[9px] font-mono font-semibold text-[#7CCFE8]/85">
              {modeLabel}
            </span>
          )}
        </div>
      </button>
    </div>
  );
};
